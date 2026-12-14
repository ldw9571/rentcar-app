-- =====================================================================
-- 0600 예약 작업과 보관 기간(자동 영구 삭제)
--   시간은 한국 시간 기준. pg_cron은 UTC로 돌기 때문에 KST-9시간으로 등록
--   파일 실제 삭제는 Storage API가 필요하므로 purge-documents Edge Function이
--   ops.retention_candidates()로 목록을 받아 지우고 ops.mark_purged()를 부름
-- =====================================================================

-- 가장 구체적인 보관 규칙: 구분값 일치 > 조직 일치 > 카테고리 일치
create or replace function ops.retention_rule_for(p_doc_type uuid, p_org uuid, p_category uuid)
returns ops.document_retention language sql stable security definer set search_path = ops, public, pg_temp as $$
  select r.* from ops.document_retention r
  where r.is_active
    and (r.doc_type_id = p_doc_type or r.doc_type_id is null)
    and (r.org_id = p_org or r.org_id is null)
    and (r.category_id is null or r.category_id in (select id from app.category_ancestors(p_category)))
  order by (r.doc_type_id is not null) desc, (r.org_id is not null) desc, (r.category_id is not null) desc, r.created_at desc
  limit 1
$$;

-- p_ahead_days일 안에 기한이 오는(0이면 이미 지난) 파일 목록
create or replace function ops.retention_candidates(p_ahead_days int default 0)
returns table (tbl text, id uuid, contract_id uuid, vehicle_id uuid, seller_id uuid, bucket text,
               file_paths text[], size_bytes bigint, due_at timestamptz)
language sql stable security definer set search_path = ops, public, pg_temp as $$
  with docs as (
    select 'contract_documents'::text tbl, d.id, d.contract_id, d.doc_type_id, array[d.file_path] paths, d.size_bytes
      from public.contract_documents d where d.purged_at is null and d.file_path is not null
    union all
    select 'signed_uploads', s.id, s.contract_id, s.doc_type_id, s.file_paths, s.size_bytes
      from public.signed_uploads s where s.purged_at is null and cardinality(s.file_paths) > 0
  ), cdocs as (
    select d.*, c.vehicle_id, c.seller_id, c.org_id, v.category_id, c.ended_at, c.verified_at, c.cancelled_at, v.sold_at,
           ops.retention_rule_for(d.doc_type_id, c.org_id, v.category_id) as r
    from docs d
    join public.contracts c on c.id = d.contract_id and not c.retention_hold and c.status in ('ended','cancelled')
    join public.vehicles v on v.id = c.vehicle_id
  ), cdue as (
    select tbl, cdocs.id, contract_id, vehicle_id, seller_id, 'contract-docs'::text bucket, paths, size_bytes,
           (case (r).basis when 'verified_at' then verified_at when 'cancelled_at' then cancelled_at
                           when 'vehicle_sold_at' then sold_at else coalesce(ended_at, cancelled_at) end)
           + case (r).unit when 'day' then make_interval(days => (r).amount) else make_interval(months => (r).amount) end as due
    from cdocs where (r).id is not null
  ), vimg as (
    select 'vehicle_images'::text tbl, i.id, null::uuid contract_id, v.id vehicle_id, v.seller_id, 'vehicle-images'::text bucket,
           array_remove(array[i.path, i.thumb_path], null) paths, i.size_bytes::bigint,
           v.sold_at + case (r).unit when 'day' then make_interval(days => (r).amount) else make_interval(months => (r).amount) end due
    from public.vehicle_images i
    join public.vehicles v on v.id = i.vehicle_id and v.status = 'sold' and v.sold_at is not null
    cross join lateral (select ops.retention_rule_for(i.doc_type_id, v.org_id, v.category_id) r) x
    where i.purged_at is null and i.path is not null and (r).id is not null and (r).basis = 'vehicle_sold_at'
      and not exists (select 1 from public.contracts c where c.vehicle_id = v.id and c.retention_hold)
  )
  select * from cdue where due <= now() + make_interval(days => p_ahead_days)
  union all
  select * from vimg where due <= now() + make_interval(days => p_ahead_days)
$$;

-- 파일을 지운 뒤 호출: 행은 남기고 경로만 비움 (sha256은 기록으로 남음)
create or replace function ops.mark_purged(p_table text, p_id uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if p_table = 'contract_documents' then
    update public.contract_documents set file_path = null, purged_at = now(),
      save_status = 'N', deleted_at = coalesce(deleted_at, now()), deleted_by_kind = coalesce(deleted_by_kind, 'system'),
      delete_reason = coalesce(delete_reason, '보관 기간 만료') where id = p_id;
  elsif p_table = 'signed_uploads' then
    update public.signed_uploads set file_paths = '{}', purged_at = now(),
      save_status = 'N', deleted_at = coalesce(deleted_at, now()), deleted_by_kind = coalesce(deleted_by_kind, 'system'),
      delete_reason = coalesce(delete_reason, '보관 기간 만료') where id = p_id;
  elsif p_table = 'vehicle_images' then
    update public.vehicle_images set path = null, thumb_path = null, purged_at = now(),
      save_status = 'N', deleted_at = coalesce(deleted_at, now()), deleted_by_kind = coalesce(deleted_by_kind, 'system'),
      delete_reason = coalesce(delete_reason, '보관 기간 만료') where id = p_id;
  elsif p_table = 'seller_document_storage' then
    update public.seller_document_storage set file_path = null, purged_at = now() where id = p_id;
  else
    raise exception 'BAD_TABLE';
  end if;
  perform app.write_audit('purge', 'public.' || p_table, p_id, null, null, null);
end $$;

-- 삭제 예정 알림 (담당 판매자). 최고마스터용 목록은 admin 함수가 retention_candidates(7)로 조회
create or replace function ops.retention_notify() returns void
language plpgsql security definer set search_path = ops, public, pg_temp as $$
declare r record;
begin
  for r in
    select seller_id, count(*) n, min(due_at) first_due
    from ops.retention_candidates(7) where due_at > now()
    group by seller_id
  loop
    perform app.notify(r.seller_id, 'retention_warning', '서류 자동 삭제 예정',
                       r.n || '개 파일이 ' || to_char(r.first_due at time zone 'Asia/Seoul', 'MM월 DD일') || '부터 보관 기간이 끝나 삭제됩니다',
                       jsonb_build_object('count', r.n));
  end loop;
end $$;

-- 매일 03:00 KST: 계약 기간 끝난 계약을 ended로, 월별 통계 집계
create or replace function ops.daily_rollover() returns void
language plpgsql security definer set search_path = ops, public, pg_temp as $$
declare v_ym text;
begin
  update public.contracts set status = 'ended', ended_at = now()
   where status = 'verified' and ends_at < (now() at time zone 'Asia/Seoul')::date;

  foreach v_ym in array array[to_char(now() at time zone 'Asia/Seoul', 'YYYY-MM'),
                               to_char((now() at time zone 'Asia/Seoul') - interval '1 month', 'YYYY-MM')]
  loop
    delete from ops.monthly_statistics where ym = v_ym;
    insert into ops.monthly_statistics(ym, org_id, seller_id, category_id, contract_count, contract_amount,
                                       commission_amount, inquiry_count)
    select v_ym, x.org_id, x.seller_id, x.category_id, sum(x.cn), sum(x.amt), sum(x.com), sum(x.inq)
    from (
      select c.org_id, c.seller_id, v.category_id, 1 cn, c.total_amount amt,
             coalesce((select s.commission_amount from ops.settlement_records s
                        where s.contract_id = c.id and s.status <> 'void'), 0) com, 0 inq
      from public.contracts c join public.vehicles v on v.id = c.vehicle_id
      where c.status in ('verified','ended') and to_char(c.verified_at at time zone 'Asia/Seoul', 'YYYY-MM') = v_ym
      union all
      select v.org_id, v.seller_id, v.category_id, 0, 0, 0, 1
      from public.inquiry_queue q join public.vehicles v on v.id = q.vehicle_id
      where to_char(q.created_at at time zone 'Asia/Seoul', 'YYYY-MM') = v_ym
    ) x
    group by x.org_id, x.seller_id, x.category_id;
  end loop;
end $$;

-- 매시간: 무응답 대기 표시 + 만료 초대 정리
create or replace function ops.hourly_maintenance() returns void
language plpgsql security definer set search_path = ops, public, pg_temp as $$
declare v_hours int := coalesce((app.setting('queue_no_response_hours', '48'))::int, 48);
begin
  update public.inquiry_queue
     set no_response_flag = true
   where status in ('consulting','contracting') and not no_response_flag
     and coalesce(last_contact_at, created_at) < now() - make_interval(hours => v_hours);
  update public.inquiry_queue
     set no_response_flag = true
   where status = 'waiting' and position = 1 and not no_response_flag
     and created_at < now() - make_interval(hours => v_hours);

  delete from public.invitations
   where expires_at < now() - interval '7 days' and use_count = 0;
end $$;

revoke all on all functions in schema ops from public, anon, authenticated;
grant execute on all functions in schema ops to service_role;

-- pg_cron 등록 (Supabase: Database > Extensions에서 pg_cron 켜기. 무료 플랜 사용 가능)
do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron;
    perform cron.schedule('daily-rollover',     '0 18 * * *', 'select ops.daily_rollover()');      -- 03:00 KST
    perform cron.schedule('retention-notify',   '0 19 * * *', 'select ops.retention_notify()');    -- 04:00 KST
    perform cron.schedule('hourly-maintenance', '5 * * * *',  'select ops.hourly_maintenance()');
  else
    raise notice 'pg_cron not available: skip schedules (local test)';
  end if;
end $$;
