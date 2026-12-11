-- =====================================================================
-- 0400 RPC 함수 (앱·마스터 웹에서 supabase.rpc()로 호출)
--   모두 security definer + 함수 안에서 역할·소유 확인
-- =====================================================================

create or replace function app.require_role(p_roles text[]) returns text
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v text := app.my_role();
begin
  if v is null or not (v = any(p_roles)) then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;
  return v;
end $$;

-- ---------------------------------------------------------------------
-- 초대
-- ---------------------------------------------------------------------
-- 가입 화면에서 초대코드 확인 (비로그인 가능). 조직 이름만 돌려줌
create or replace function public.validate_invite_code(p_code text)
returns table (valid boolean, kind text, org_name text)
language sql stable security definer set search_path = public, pg_temp as $$
  select true, i.kind, o.name
  from public.invitations i left join public.organizations o on o.id = i.org_id
  where i.code = p_code and i.expires_at > now() and i.use_count < i.max_uses
  union all
  select false, null, null
  where not exists (select 1 from public.invitations i
                    where i.code = p_code and i.expires_at > now() and i.use_count < i.max_uses)
$$;

-- MASTER가 판매자 초대 링크 발급 (조직에 can_invite_sellers가 켜져 있을 때)
create or replace function public.invite_seller(p_team_id uuid default null, p_preset text default 'normal',
                                               p_target_phone text default null)
returns table (code text, expires_at timestamptz)
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_org uuid := app.my_org();
  v_hours int := coalesce((app.setting('invite_expire_hours', '72'))::int, 72);
begin
  perform app.require_role(array['master']);
  if not exists (select 1 from public.organizations where id = v_org and can_invite_sellers and status = 'active') then
    raise exception 'INVITE_NOT_ALLOWED' using errcode = '42501';
  end if;
  if p_team_id is not null and not exists (select 1 from public.teams where id = p_team_id and org_id = v_org) then
    raise exception 'TEAM_NOT_IN_ORG';
  end if;
  return query
  insert into public.invitations(kind, org_id, team_id, preset, target_phone, expires_at, created_by, created_by_kind)
  values ('seller', v_org, p_team_id, coalesce(p_preset, 'normal'), nullif(app.normalize_phone(p_target_phone), ''),
          now() + make_interval(hours => v_hours), auth.uid(), 'master')
  returning invitations.code, invitations.expires_at;
end $$;

-- MASTER가 자기 조직 판매자 정지·해제
create or replace function public.master_set_member_status(p_user_id uuid, p_status text)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform app.require_role(array['master']);
  if p_status not in ('active','suspended') then raise exception 'BAD_STATUS'; end if;
  update public.profiles set status = p_status
   where user_id = p_user_id and org_id = app.my_org() and role = 'seller';
  if not found then raise exception 'NOT_FOUND'; end if;
end $$;

-- ---------------------------------------------------------------------
-- 검색
-- ---------------------------------------------------------------------
create or replace function app.category_descendants(p_id uuid) returns setof uuid
language sql stable security definer set search_path = public, pg_temp as $$
  with recursive t as (
    select id from public.vehicle_categories where id = p_id
    union all
    select c.id from public.vehicle_categories c join t on c.parent_id = t.id
  ) select id from t
$$;

create or replace function app.category_ancestors(p_id uuid) returns table (id uuid, level smallint)
language sql stable security definer set search_path = public, pg_temp as $$
  with recursive t as (
    select c.id, c.parent_id, c.level from public.vehicle_categories c where c.id = p_id
    union all
    select c.id, c.parent_id, c.level from public.vehicle_categories c join t on c.id = t.parent_id
  ) select t.id, t.level from t
$$;

-- filters: {category_id, q, price_max, price_min, term_months, deposit_max, fuel}
-- sort: popular(문의 많은 순) | price_asc | price_desc | newest
create or replace function public.search_vehicles(p_filters jsonb default '{}', p_sort text default 'popular',
                                                  p_page int default 0, p_page_size int default 20)
returns table (id uuid, title text, year int, mileage_km int, fuel text, accident_grade text,
               monthly_price bigint, deposit bigint, term_months int, status text, category_id uuid,
               seller_id uuid, thumb_path text, queue_count int, created_at timestamptz, total_count bigint)
language sql stable security definer set search_path = public, pg_temp as $$
  with base as (
    select v.*,
           (select count(*)::int from public.inquiry_queue q
             where q.vehicle_id = v.id and q.status in ('waiting','consulting','contracting')) as qn,
           (select i.thumb_path from public.vehicle_images i
             where i.vehicle_id = v.id and i.save_status = 'Y' order by i.sort_order limit 1) as thumb
    from public.vehicles v
    where v.status in ('active','reserved')
      and (p_filters->>'category_id' is null
           or v.category_id in (select app.category_descendants((p_filters->>'category_id')::uuid)))
      and (p_filters->>'q' is null or v.title ilike '%' || (p_filters->>'q') || '%')
      and (p_filters->>'price_max' is null or v.monthly_price <= (p_filters->>'price_max')::bigint)
      and (p_filters->>'price_min' is null or v.monthly_price >= (p_filters->>'price_min')::bigint)
      and (p_filters->>'term_months' is null or v.term_months = (p_filters->>'term_months')::int)
      and (p_filters->>'deposit_max' is null or v.deposit <= (p_filters->>'deposit_max')::bigint)
      and (p_filters->>'fuel' is null or v.fuel = p_filters->>'fuel')
  )
  select b.id, b.title, b.year, b.mileage_km, b.fuel, b.accident_grade, b.monthly_price, b.deposit,
         b.term_months, b.status, b.category_id, b.seller_id, b.thumb, b.qn, b.created_at,
         count(*) over ()
  from base b
  order by
    case when p_sort = 'popular' then b.qn end desc nulls last,
    case when p_sort = 'price_asc' then b.monthly_price end asc,
    case when p_sort = 'price_desc' then b.monthly_price end desc,
    b.created_at desc
  limit least(greatest(p_page_size, 1), 50) offset greatest(p_page, 0) * least(greatest(p_page_size, 1), 50)
$$;

-- ---------------------------------------------------------------------
-- 문의 대기열
-- ---------------------------------------------------------------------
-- 순번을 1..n으로 다시 매김 (순번 바꾸는 유일한 함수)
create or replace function app.queue_reorder(p_vehicle uuid) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  with ranked as (
    select id, row_number() over (order by position nulls last, created_at) as rn
    from public.inquiry_queue
    where vehicle_id = p_vehicle and status in ('waiting','consulting','contracting')
  )
  update public.inquiry_queue q set position = r.rn
  from ranked r where q.id = r.id and q.position is distinct from r.rn;
  update public.inquiry_queue set position = null
   where vehicle_id = p_vehicle and position is not null
     and status not in ('waiting','consulting','contracting');
end $$;

create or replace function app.queue_log(p_q public.inquiry_queue, p_to_status text, p_to_pos int, p_reason text)
returns void language sql security definer set search_path = public, pg_temp as $$
  insert into public.inquiry_queue_history(queue_id, vehicle_id, from_status, to_status, from_position, to_position,
                                           actor_kind, actor_id, reason)
  values (p_q.id, p_q.vehicle_id, p_q.status, p_to_status, p_q.position, p_to_pos,
          app.actor_kind(), app.actor_id(), p_reason)
$$;

create or replace function public.queue_join(p_vehicle_id uuid)
returns table (queue_id uuid, my_position int, total int)
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v public.vehicles%rowtype;
  q public.inquiry_queue%rowtype;
  n int;
begin
  perform app.require_role(array['user']);
  select * into v from public.vehicles where id = p_vehicle_id and status in ('active','reserved') for update;
  if not found then raise exception 'VEHICLE_NOT_AVAILABLE'; end if;
  if exists (select 1 from public.inquiry_queue where vehicle_id = p_vehicle_id and user_id = auth.uid()
               and status in ('waiting','consulting','contracting')) then
    raise exception 'ALREADY_IN_QUEUE';
  end if;
  select coalesce(max(position), 0) + 1 into n from public.inquiry_queue
   where vehicle_id = p_vehicle_id and status in ('waiting','consulting','contracting');
  insert into public.inquiry_queue(vehicle_id, user_id, seller_id, position)
  values (p_vehicle_id, auth.uid(), v.seller_id, n) returning * into q;
  insert into public.inquiry_queue_history(queue_id, vehicle_id, to_status, to_position, actor_kind, actor_id)
  values (q.id, q.vehicle_id, 'waiting', n, 'user', auth.uid());
  perform app.notify(v.seller_id, 'queue_join', '새 문의 대기', v.title || ' 차량에 ' || n || '번째 대기 고객이 등록됐습니다',
                     jsonb_build_object('vehicle_id', v.id, 'queue_id', q.id));
  return query select q.id, n, n;
end $$;

create or replace function app.queue_finish(p_q public.inquiry_queue, p_status text, p_reason text)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_first uuid;
  v_title text;
begin
  perform app.queue_log(p_q, p_status, null, p_reason);
  update public.inquiry_queue set status = p_status, position = null where id = p_q.id;
  perform app.queue_reorder(p_q.vehicle_id);
  -- 맨 앞이 바뀌었으면 새 1번에게 알림
  if p_q.position = 1 then
    select q.user_id, v.title into v_first, v_title
      from public.inquiry_queue q join public.vehicles v on v.id = q.vehicle_id
     where q.vehicle_id = p_q.vehicle_id and q.position = 1;
    if v_first is not null then
      perform app.notify(v_first, 'queue_front', '내 차례가 됐어요', v_title || ' 상담 순서가 1번이 됐습니다',
                         jsonb_build_object('vehicle_id', p_q.vehicle_id));
    end if;
  end if;
end $$;

create or replace function public.queue_cancel(p_queue_id uuid)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare q public.inquiry_queue%rowtype;
begin
  select * into q from public.inquiry_queue
   where id = p_queue_id and user_id = auth.uid() and status in ('waiting','consulting') for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  perform app.queue_finish(q, 'cancelled', '고객 취소');
  perform app.notify(q.seller_id, 'queue_cancel', '대기 취소', '대기 고객이 문의를 취소했습니다',
                     jsonb_build_object('vehicle_id', q.vehicle_id));
end $$;

create or replace function public.queue_my_position(p_vehicle_id uuid)
returns table (queue_id uuid, my_position int, status text, total int)
language sql stable security definer set search_path = public, pg_temp as $$
  select q.id, q.position, q.status,
         (select count(*)::int from public.inquiry_queue x
           where x.vehicle_id = p_vehicle_id and x.status in ('waiting','consulting','contracting'))
  from public.inquiry_queue q
  where q.vehicle_id = p_vehicle_id and q.user_id = auth.uid()
    and q.status in ('waiting','consulting','contracting')
$$;

-- 누구나: 순번·상태만 있는 익명 목록 (내 행만 is_me 표시)
create or replace function public.queue_public_view(p_vehicle_id uuid)
returns table (queue_position int, status text, is_me boolean, since timestamptz)
language sql stable security definer set search_path = public, pg_temp as $$
  select q.position, q.status, q.user_id = auth.uid(), q.created_at
  from public.inquiry_queue q
  join public.vehicles v on v.id = q.vehicle_id and v.status in ('active','reserved')
  where q.vehicle_id = p_vehicle_id and q.status in ('waiting','consulting','contracting')
  order by q.position
$$;

-- 판매자: 내 매물 대기 고객 (이름 마스킹, 연락처는 상담 중부터)
create or replace function public.seller_queue(p_vehicle_id uuid default null)
returns table (queue_id uuid, vehicle_id uuid, vehicle_title text, queue_position int, status text,
               customer_name text, customer_phone text, last_contact_at timestamptz,
               no_response boolean, memo text, created_at timestamptz)
language sql stable security definer set search_path = public, pg_temp as $$
  select q.id, q.vehicle_id, v.title, q.position, q.status,
         case when char_length(p.name) <= 1 then p.name
              else left(p.name, 1) || repeat('*', greatest(char_length(p.name) - 2, 1)) ||
                   case when char_length(p.name) > 2 then right(p.name, 1) else '' end end,
         case when q.status in ('consulting','contracting') then p.phone
              else left(p.phone, 3) || '-****-' || right(p.phone, 4) end,
         q.last_contact_at, q.no_response_flag, q.memo, q.created_at
  from public.inquiry_queue q
  join public.vehicles v on v.id = q.vehicle_id
  join public.profiles p on p.user_id = q.user_id
  where q.seller_id = auth.uid() and app.my_role() = 'seller'
    and (p_vehicle_id is null or q.vehicle_id = p_vehicle_id)
    and q.status in ('waiting','consulting','contracting')
  order by v.title, q.position
$$;

-- 판매자 상태 변경: consulting | contracting | completed | gave_up | skip(순번 넘김: 맨 뒤로)
create or replace function public.queue_set_status(p_queue_id uuid, p_status text, p_reason text default null,
                                                   p_memo text default null)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare
  q public.inquiry_queue%rowtype;
  v_last int;
begin
  perform app.require_role(array['seller']);
  select * into q from public.inquiry_queue
   where id = p_queue_id and seller_id = auth.uid() and status in ('waiting','consulting','contracting') for update;
  if not found then raise exception 'NOT_FOUND'; end if;

  if p_memo is not null then
    update public.inquiry_queue set memo = p_memo where id = q.id;
  end if;

  if p_status in ('consulting','contracting') then
    perform app.queue_log(q, p_status, q.position, p_reason);
    update public.inquiry_queue
       set status = p_status, last_contact_at = now(), no_response_flag = false
     where id = q.id;
    if p_status = 'consulting' then
      perform app.notify(q.user_id, 'queue_consulting', '상담이 시작됐어요', '판매자가 상담을 시작했습니다',
                         jsonb_build_object('vehicle_id', q.vehicle_id));
    end if;
  elsif p_status in ('completed','gave_up') then
    perform app.queue_finish(q, p_status, p_reason);
  elsif p_status in ('skip','skipped') then
    select coalesce(max(position), 0) + 1 into v_last from public.inquiry_queue
     where vehicle_id = q.vehicle_id and status in ('waiting','consulting','contracting');
    perform app.queue_log(q, 'skipped', v_last - 1, p_reason);
    update public.inquiry_queue set status = 'waiting', position = v_last, last_contact_at = now() where id = q.id;
    perform app.queue_reorder(q.vehicle_id);
    perform app.notify(q.user_id, 'queue_skipped', '대기 순번이 바뀌었어요', coalesce(p_reason, '판매자가 순번을 넘겼습니다'),
                       jsonb_build_object('vehicle_id', q.vehicle_id));
  else
    raise exception 'BAD_STATUS';
  end if;
end $$;

-- ---------------------------------------------------------------------
-- 매물 상태
-- ---------------------------------------------------------------------
create or replace function public.vehicle_approve(p_vehicle_id uuid, p_ok boolean, p_reason text default null)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare v public.vehicles%rowtype;
begin
  perform app.require_role(array['master']);
  if not app.has_perm('listing.approve') then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  select * into v from public.vehicles where id = p_vehicle_id and org_id = app.my_org() and status = 'pending' for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  update public.vehicles
     set status = case when p_ok then 'active' else 'draft' end,
         approved_by = case when p_ok then auth.uid() end,
         approved_at = case when p_ok then now() end,
         reject_reason = case when p_ok then null else p_reason end
   where id = v.id;
  perform app.notify(v.seller_id, 'vehicle_review', case when p_ok then '매물 승인' else '매물 반려' end,
                     v.title || case when p_ok then ' 매물이 게시됐습니다' else ' 매물이 반려됐습니다: ' || coalesce(p_reason, '') end,
                     jsonb_build_object('vehicle_id', v.id));
end $$;

create or replace function public.vehicle_set_hidden(p_vehicle_id uuid, p_hidden boolean)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform app.require_role(array['master']);
  update public.vehicles set status = case when p_hidden then 'hidden' else 'active' end
   where id = p_vehicle_id and org_id = app.my_org() and status in ('active','hidden','reserved');
  if not found then raise exception 'NOT_FOUND'; end if;
end $$;

create or replace function public.vehicle_mark_sold(p_vehicle_id uuid)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  perform app.require_role(array['seller']);
  update public.vehicles set status = 'sold', sold_at = now()
   where id = p_vehicle_id and seller_id = auth.uid() and status in ('active','reserved','hidden');
  if not found then raise exception 'NOT_FOUND'; end if;
end $$;

-- 판매 완료 시 남은 대기 자동 마감 + 알림
create or replace function app.on_vehicle_sold() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare q public.inquiry_queue%rowtype;
begin
  if new.status = 'sold' and old.status <> 'sold' then
    for q in select * from public.inquiry_queue
              where vehicle_id = new.id and status in ('waiting','consulting','contracting') for update
    loop
      perform app.queue_log(q, 'closed', null, '차량 판매 완료');
      update public.inquiry_queue set status = 'closed', position = null where id = q.id;
      perform app.notify(q.user_id, 'queue_closed', '대기 마감', new.title || ' 차량이 판매 완료되어 대기가 마감됐습니다',
                         jsonb_build_object('vehicle_id', new.id));
    end loop;
  end if;
  return new;
end $$;
create trigger vehicle_sold after update of status on public.vehicles
  for each row execute function app.on_vehicle_sold();

-- 관심 차량 가격·상태 변경 알림
create or replace function app.on_vehicle_changed_notify_favorites() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if (new.monthly_price <> old.monthly_price or new.status <> old.status) and old.status in ('active','reserved') then
    insert into public.notifications(user_id, kind, title, body, data)
    select f.user_id, 'favorite_changed', '관심 차량 변경',
           new.title || case when new.monthly_price <> old.monthly_price
                             then ' 월 요금이 ' || to_char(new.monthly_price, 'FM999,999,999') || '원으로 바뀌었습니다'
                             else ' 상태가 바뀌었습니다' end,
           jsonb_build_object('vehicle_id', new.id)
    from public.favorites f
    join public.profiles p on p.user_id = f.user_id
    where f.vehicle_id = new.id and coalesce((p.notification_settings->>'price_change')::boolean, true);
  end if;
  return new;
end $$;
create trigger vehicle_fav_notify after update on public.vehicles
  for each row execute function app.on_vehicle_changed_notify_favorites();

-- ---------------------------------------------------------------------
-- 계약
-- ---------------------------------------------------------------------
-- terms: {monthly_price, deposit, term_months, started_at}
create or replace function public.contract_create(p_queue_id uuid, p_terms jsonb default '{}')
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare
  q public.inquiry_queue%rowtype;
  v public.vehicles%rowtype;
  v_id uuid;
  v_monthly bigint; v_deposit bigint; v_term int; v_start date;
begin
  perform app.require_role(array['seller']);
  select * into q from public.inquiry_queue
   where id = p_queue_id and seller_id = auth.uid() and status in ('waiting','consulting','contracting') for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  select * into v from public.vehicles where id = q.vehicle_id for update;
  if v.status not in ('active','reserved') then raise exception 'VEHICLE_NOT_AVAILABLE'; end if;
  if exists (select 1 from public.contracts where vehicle_id = v.id and status in ('draft','sent','signed_uploaded')) then
    raise exception 'CONTRACT_IN_PROGRESS';
  end if;

  v_monthly := coalesce((p_terms->>'monthly_price')::bigint, v.monthly_price);
  v_deposit := coalesce((p_terms->>'deposit')::bigint, v.deposit);
  v_term    := coalesce((p_terms->>'term_months')::int, v.term_months);
  v_start   := coalesce((p_terms->>'started_at')::date, current_date);

  insert into public.contracts(vehicle_id, seller_id, org_id, user_id, queue_id, monthly_price, deposit, term_months,
                               total_amount, started_at, ends_at)
  values (v.id, v.seller_id, v.org_id, q.user_id, q.id, v_monthly, v_deposit, v_term,
          v_monthly * v_term, v_start, (v_start + make_interval(months => v_term))::date - 1)
  returning id into v_id;

  if q.status <> 'contracting' then
    perform app.queue_log(q, 'contracting', q.position, '계약 생성');
    update public.inquiry_queue set status = 'contracting', last_contact_at = now() where id = q.id;
  end if;
  update public.vehicles set status = 'reserved' where id = v.id and status = 'active';
  return v_id;
end $$;

create or replace function public.contract_cancel(p_contract_id uuid, p_reason text)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare c public.contracts%rowtype;
begin
  select * into c from public.contracts where id = p_contract_id for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if not (c.seller_id = auth.uid() or (app.my_role() = 'master' and c.org_id = app.my_org()) or app.is_service()) then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;
  if c.status in ('ended','cancelled') then raise exception 'ALREADY_CLOSED'; end if;
  update public.contracts set status = 'cancelled', cancelled_at = now(), cancel_reason = p_reason where id = c.id;
  -- 정산 무효
  update ops.settlement_records set status = 'void' where contract_id = c.id;
  -- 계약 전이면 차량 다시 게시, 대기 건은 포기 처리
  if c.status <> 'verified' then
    update public.vehicles set status = 'active' where id = c.vehicle_id and status = 'reserved';
    if c.queue_id is not null then
      perform app.queue_finish(q, 'gave_up', '계약 취소')
        from public.inquiry_queue q where q.id = c.queue_id and q.status in ('waiting','consulting','contracting');
    end if;
  end if;
  perform app.notify(c.user_id, 'contract_cancelled', '계약 취소', coalesce(p_reason, '계약이 취소됐습니다'),
                     jsonb_build_object('contract_id', c.id));
end $$;

-- 판매자가 계약 서류를 계약에 붙이고(send-documents Edge Function이 파일 복사 후 판매자 JWT로 호출) 고객에게 전달
create or replace function public.contract_document_register(
  p_contract_id uuid, p_seller_doc_id uuid, p_file_path text, p_sha256 text, p_size bigint,
  p_purpose text default 'sign', p_doc_type_id uuid default null, p_name text default null)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare
  c public.contracts%rowtype;
  v_doc uuid;
  v_type uuid := p_doc_type_id;
  v_name text := p_name;
begin
  perform app.require_role(array['seller']);
  select * into c from public.contracts where id = p_contract_id and seller_id = auth.uid() for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if c.status in ('verified','ended','cancelled') then raise exception 'CONTRACT_CLOSED'; end if;
  if p_file_path is null or p_file_path not like p_contract_id::text || '/%' then raise exception 'BAD_PATH'; end if;
  if p_seller_doc_id is not null then
    select coalesce(v_type, doc_type_id), coalesce(v_name, name) into v_type, v_name
      from public.seller_document_storage where id = p_seller_doc_id and seller_id = auth.uid() and save_status = 'Y';
    if not found then raise exception 'SOURCE_NOT_FOUND'; end if;
  end if;

  insert into public.contract_documents(contract_id, doc_type_id, source_doc_id, name, file_path, size_bytes, sha256,
                                        requires_signature, version)
  values (c.id, v_type, p_seller_doc_id, coalesce(v_name, '계약 서류'), p_file_path, p_size, p_sha256,
          p_purpose = 'sign',
          1 + (select count(*) from public.contract_documents where contract_id = c.id and source_doc_id is not distinct from p_seller_doc_id))
  returning id into v_doc;

  insert into public.document_deliveries(seller_doc_id, contract_document_id, seller_id, user_id, contract_id, purpose)
  values (p_seller_doc_id, v_doc, c.seller_id, c.user_id, c.id, coalesce(p_purpose, 'view'));

  if p_purpose = 'sign' and c.status = 'draft' then
    update public.contracts set status = 'sent', sent_at = now() where id = c.id;
  end if;
  perform app.notify(c.user_id, 'document_received', '새 서류가 도착했어요',
                     coalesce(v_name, '계약 서류') || case when p_purpose = 'sign' then ' · 서명이 필요합니다' else '' end,
                     jsonb_build_object('contract_id', c.id, 'document_id', v_doc));
  return v_doc;
end $$;

-- 고객이 서류를 내려받음 표시
create or replace function public.delivery_mark_downloaded(p_delivery_id uuid)
returns void language sql security definer set search_path = public, pg_temp as $$
  update public.document_deliveries
     set status = case when status = 'sent' then 'downloaded' else status end,
         downloaded_at = coalesce(downloaded_at, now())
   where id = p_delivery_id and user_id = auth.uid() and save_status = 'Y'
$$;

-- 고객 서명본 등록 (upload-signed Edge Function이 압축·PDF 묶기 후 고객 JWT로 호출)
create or replace function public.signed_upload_register(
  p_contract_id uuid, p_document_id uuid, p_file_paths text[], p_page_count int, p_mime text,
  p_size bigint, p_sha256 text, p_device text default null)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare
  c public.contracts%rowtype;
  v_id uuid;
  v_type uuid;
  p text;
begin
  perform app.require_role(array['user']);
  select * into c from public.contracts where id = p_contract_id and user_id = auth.uid() for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if c.status not in ('sent','signed_uploaded') then raise exception 'CONTRACT_NOT_AWAITING_SIGNATURE'; end if;
  if coalesce(array_length(p_file_paths, 1), 0) = 0
     or array_length(p_file_paths, 1) > coalesce((app.setting('signed_upload_max_pages', '5'))::int, 5) then
    raise exception 'BAD_FILES';
  end if;
  foreach p in array p_file_paths loop
    if p not like c.id::text || '/signed/%' then raise exception 'BAD_PATH'; end if;
  end loop;
  if p_document_id is not null and not exists (select 1 from public.contract_documents
                                               where id = p_document_id and contract_id = c.id) then
    raise exception 'DOCUMENT_NOT_IN_CONTRACT';
  end if;
  select id into v_type from public.doc_types
   where 'signed_upload' = any(applies_to) and is_default and is_active and org_id is null
   order by sort_order limit 1;

  insert into public.signed_uploads(contract_id, document_id, doc_type_id, uploader_id, file_paths, page_count, mime,
                                    size_bytes, sha256, device_info)
  values (c.id, p_document_id, v_type, auth.uid(), p_file_paths, coalesce(p_page_count, 1), p_mime, p_size, p_sha256, p_device)
  returning id into v_id;

  update public.contracts set status = 'signed_uploaded', signed_uploaded_at = now() where id = c.id;
  update public.document_deliveries set status = 'uploaded'
   where contract_id = c.id and purpose = 'sign' and status in ('sent','downloaded')
     and (p_document_id is null or contract_document_id = p_document_id);
  perform app.notify(c.seller_id, 'signed_uploaded', '서명본이 올라왔어요', '고객이 자필 서명본을 올렸습니다. 확인해 주세요',
                     jsonb_build_object('contract_id', c.id, 'upload_id', v_id));
  return v_id;
end $$;

create or replace function public.signed_upload_review(p_upload_id uuid, p_accept boolean, p_reason text default null)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare
  u public.signed_uploads%rowtype;
  c public.contracts%rowtype;
begin
  perform app.require_role(array['seller']);
  select * into u from public.signed_uploads where id = p_upload_id and save_status = 'Y' and review_status = 'pending' for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  select * into c from public.contracts where id = u.contract_id and seller_id = auth.uid() for update;
  if not found then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  if not p_accept and coalesce(trim(p_reason), '') = '' then raise exception 'REASON_REQUIRED'; end if;

  update public.signed_uploads
     set review_status = case when p_accept then 'accepted' else 'rejected' end,
         reviewed_by = auth.uid(), reviewed_at = now(),
         reject_reason = case when p_accept then null else p_reason end
   where id = u.id;

  if p_accept then
    update public.document_deliveries set status = 'accepted'
     where contract_id = c.id and purpose = 'sign' and status = 'uploaded';
    perform app.notify(c.user_id, 'signed_accepted', '서명본 확인 완료', '판매자가 서명본을 승인했습니다',
                       jsonb_build_object('contract_id', c.id));
  else
    -- 반려: 계약은 sent로 돌아가고 고객이 다시 올림
    update public.contracts set status = 'sent' where id = c.id and status = 'signed_uploaded';
    update public.document_deliveries set status = 'downloaded'
     where contract_id = c.id and purpose = 'sign' and status = 'uploaded';
    perform app.notify(c.user_id, 'signed_rejected', '서명본이 반려됐어요', p_reason,
                       jsonb_build_object('contract_id', c.id, 'upload_id', u.id));
  end if;
end $$;

-- ---------------------------------------------------------------------
-- 수수료 규칙 선택 (ops) — 가장 구체적인 규칙 하나
-- ---------------------------------------------------------------------
create or replace function ops.pick_commission_rule(p_contract_id uuid)
returns ops.commission_rules language sql stable security definer set search_path = ops, public, pg_temp as $$
  with c as (
    select ct.*, v.category_id as cat, coalesce(ct.verified_at, now())::date as d
    from public.contracts ct join public.vehicles v on v.id = ct.vehicle_id
    where ct.id = p_contract_id
  ), anc as (
    select a.id, a.level from c, app.category_ancestors(c.cat) a
  )
  select r.*
  from ops.commission_rules r, c
  where r.is_active
    and c.d >= r.valid_from and (r.valid_to is null or c.d <= r.valid_to)
    and (r.org_id is null or r.org_id = c.org_id)
    and (r.category_id is null or r.category_id in (select id from anc))
    and (r.term_min is null or c.term_months >= r.term_min)
    and (r.term_max is null or c.term_months <= r.term_max)
  order by
    (case when r.org_id is not null then 4 else 0 end
     + coalesce((select case anc.level when 3 then 3 when 2 then 2 else 1 end from anc where anc.id = r.category_id), 0)
     + case when r.term_min is not null or r.term_max is not null then 1 else 0 end) desc,
    r.priority desc, r.created_at desc
  limit 1
$$;

create or replace function ops.compute_commission(r ops.commission_rules, c public.contracts)
returns table (base_amount bigint, commission bigint)
language plpgsql immutable as $$
declare
  b bigint := case r.base when 'monthly_price' then c.monthly_price
                          when 'first_month' then c.monthly_price
                          else c.total_amount end;
  x numeric := 0;
  t jsonb;
  prev bigint := 0;
  cap bigint;
begin
  if r.calc_type = 'flat' then
    x := r.flat_amount;
  elsif r.calc_type = 'percent' then
    x := b * r.rate_bp / 10000.0;
  else
    -- 구간별: 각 구간에 해당하는 금액에 그 구간 요율 적용 (누진)
    for t in select * from jsonb_array_elements(r.tiers) loop
      cap := nullif(t->>'upto', '')::bigint;
      if b > prev then
        x := x + (least(b, coalesce(cap, b)) - prev) * (t->>'rate_bp')::int / 10000.0;
      end if;
      exit when cap is null or b <= cap;
      prev := cap;
    end loop;
  end if;
  if r.min_amount is not null then x := greatest(x, r.min_amount); end if;
  if r.max_amount is not null then x := least(x, r.max_amount); end if;
  return query select b, round(x)::bigint;
end $$;

create or replace function ops.create_settlement(p_contract_id uuid) returns void
language plpgsql security definer set search_path = ops, public, pg_temp as $$
declare
  c public.contracts%rowtype;
  r ops.commission_rules;
  d jsonb;
  res record;
begin
  select * into c from public.contracts where id = p_contract_id;
  r := ops.pick_commission_rule(p_contract_id);
  if r.id is null then
    -- 기본 수수료: system_settings.default_commission = {"calc_type":"percent","rate_bp":200,"base":"total_amount"}
    d := app.setting('default_commission', '{"calc_type":"percent","rate_bp":0,"base":"total_amount"}');
    r := jsonb_populate_record(null::ops.commission_rules,
           d || jsonb_build_object('name', '기본 수수료', 'is_active', true, 'priority', 0, 'payer', coalesce(d->>'payer', 'org')));
  end if;
  select * into res from ops.compute_commission(r, c);
  insert into ops.settlement_records(contract_id, rule_id, rule_snapshot, base_amount, commission_amount)
  values (c.id, r.id, to_jsonb(r), res.base_amount, res.commission)
  on conflict (contract_id) do update
    set rule_id = excluded.rule_id, rule_snapshot = excluded.rule_snapshot, base_amount = excluded.base_amount,
        commission_amount = excluded.commission_amount, status = 'expected'
    where ops.settlement_records.status = 'void';
end $$;

-- 서명본 승인 뒤 차량 인도 확인 → verified (정산 기록 생성, 공개 실적 반영)
create or replace function public.contract_verify(p_contract_id uuid)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare c public.contracts%rowtype;
begin
  perform app.require_role(array['seller']);
  select * into c from public.contracts where id = p_contract_id and seller_id = auth.uid() for update;
  if not found then raise exception 'NOT_FOUND'; end if;
  if c.status <> 'signed_uploaded' then raise exception 'BAD_STATE'; end if;
  if not exists (select 1 from public.signed_uploads where contract_id = c.id and review_status = 'accepted' and save_status = 'Y') then
    raise exception 'SIGNED_UPLOAD_NOT_ACCEPTED';
  end if;
  update public.contracts set status = 'verified', verified_at = now() where id = c.id;
  perform ops.create_settlement(c.id);
  if c.queue_id is not null then
    perform app.queue_finish(q, 'completed', '계약 확정')
      from public.inquiry_queue q where q.id = c.queue_id and q.status in ('waiting','consulting','contracting');
  end if;
  update public.vehicles set status = 'sold', sold_at = now() where id = c.vehicle_id and status <> 'sold';
  perform app.notify(c.user_id, 'contract_verified', '계약 확정', '계약이 확정됐습니다. 후기를 남겨 주세요',
                     jsonb_build_object('contract_id', c.id));
end $$;

-- ---------------------------------------------------------------------
-- 서류 소프트 삭제
-- ---------------------------------------------------------------------
-- p_table: contract_documents | signed_uploads | document_deliveries | seller_document_storage | vehicle_images
create or replace function public.doc_soft_delete(p_table text, p_id uuid, p_reason text default null)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_role text := app.my_role();
  v_contract uuid;
  c public.contracts%rowtype;
  v_owner uuid;
  v_org uuid;
begin
  if p_table not in ('contract_documents','signed_uploads','document_deliveries','seller_document_storage','vehicle_images') then
    raise exception 'BAD_TABLE';
  end if;
  if v_role is null and not app.is_service() then raise exception 'FORBIDDEN' using errcode = '42501'; end if;

  if p_table = 'seller_document_storage' then
    -- 개인 보관함: 본인은 언제든 (계약 서류는 계약에 복사본이 따로 있음)
    select seller_id into v_owner from public.seller_document_storage where id = p_id and save_status = 'Y';
    if v_owner is null or (v_owner <> auth.uid() and not app.is_service()) then raise exception 'NOT_FOUND'; end if;
  elsif p_table = 'vehicle_images' then
    select v.seller_id, v.org_id into v_owner, v_org
      from public.vehicle_images i join public.vehicles v on v.id = i.vehicle_id
     where i.id = p_id and i.save_status = 'Y';
    if v_owner is null then raise exception 'NOT_FOUND'; end if;
    if not (v_owner = auth.uid() or (v_role = 'master' and v_org = app.my_org()) or app.is_service()) then
      raise exception 'FORBIDDEN' using errcode = '42501';
    end if;
  else
    execute format('select contract_id from public.%I where id = $1 and save_status = ''Y''', p_table)
      into v_contract using p_id;
    select * into c from public.contracts where id = v_contract;
    if not found then raise exception 'NOT_FOUND'; end if;
    if not (c.seller_id = auth.uid() or (v_role = 'master' and c.org_id = app.my_org()) or app.is_service()) then
      raise exception 'FORBIDDEN' using errcode = '42501';
    end if;
    -- 진행 중인 계약(발송~기간 종료)의 서류는 아무도 못 지움
    if c.status not in ('ended','cancelled') then
      raise exception 'CONTRACT_ACTIVE' using hint = '계약이 끝난 뒤(만료·취소)에만 삭제할 수 있습니다';
    end if;
  end if;

  execute format(
    'update public.%I set save_status = ''N'', deleted_by = $1, deleted_by_kind = $2, deleted_at = now(), delete_reason = $3
      where id = $4 and save_status = ''Y''', p_table)
    using app.actor_id(), app.actor_kind(), p_reason, p_id;
end $$;

-- 고객: 자기 문서함에서 숨기기만 (서버·판매자 쪽에는 그대로)
create or replace function public.doc_user_hide(p_table text, p_id uuid)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if p_table = 'document_deliveries' then
    update public.document_deliveries set user_hidden_at = now() where id = p_id and user_id = auth.uid();
  elsif p_table = 'signed_uploads' then
    update public.signed_uploads set user_hidden_at = now() where id = p_id and uploader_id = auth.uid();
  elsif p_table = 'contract_documents' then
    update public.contract_documents d set user_hidden_at = now()
      from public.contracts c where d.id = p_id and c.id = d.contract_id and c.user_id = auth.uid();
  else
    raise exception 'BAD_TABLE';
  end if;
  if not found then raise exception 'NOT_FOUND'; end if;
end $$;

-- 구분값별 일괄 삭제 대상 (미리보기와 실행이 같은 조건을 씀)
create or replace function app.bulk_targets(p_doc_type_id uuid, p_ended_before date, p_org_id uuid)
returns table (tbl text, id uuid, size_bytes bigint)
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  v_role text := app.my_role();
  v_org uuid := p_org_id;
  v_seller uuid;
begin
  if app.is_service() then
    null;                                   -- 최고마스터: 전체 (p_org_id로 좁히기 가능)
  elsif v_role = 'master' then
    v_org := app.my_org();
  elsif v_role = 'seller' then
    v_org := app.my_org(); v_seller := auth.uid();
  else
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  return query
  with ended as (
    select c.id from public.contracts c
    where c.status in ('ended','cancelled')
      and (v_org is null or c.org_id = v_org)
      and (v_seller is null or c.seller_id = v_seller)
      and (p_ended_before is null or coalesce(c.ended_at, c.cancelled_at)::date < p_ended_before)
  )
  select 'contract_documents', d.id, coalesce(d.size_bytes, 0) from public.contract_documents d
   where d.contract_id in (select ended.id from ended) and d.save_status = 'Y' and d.doc_type_id = p_doc_type_id
  union all
  select 'signed_uploads', s.id, coalesce(s.size_bytes, 0) from public.signed_uploads s
   where s.contract_id in (select ended.id from ended) and s.save_status = 'Y' and s.doc_type_id = p_doc_type_id;
end $$;

create or replace function public.doc_bulk_preview(p_doc_type_id uuid, p_ended_before date default null,
                                                   p_org_id uuid default null)
returns table (doc_count bigint, total_bytes bigint)
language sql stable security definer set search_path = public, pg_temp as $$
  select count(*), coalesce(sum(size_bytes), 0)::bigint from app.bulk_targets(p_doc_type_id, p_ended_before, p_org_id)
$$;

create or replace function public.doc_bulk_soft_delete(p_doc_type_id uuid, p_ended_before date default null,
                                                       p_org_id uuid default null, p_reason text default '일괄 삭제')
returns bigint language plpgsql security definer set search_path = public, pg_temp as $$
declare
  r record;
  n bigint := 0;
begin
  for r in select * from app.bulk_targets(p_doc_type_id, p_ended_before, p_org_id) loop
    execute format(
      'update public.%I set save_status = ''N'', deleted_by = $1, deleted_by_kind = $2, deleted_at = now(), delete_reason = $3
        where id = $4 and save_status = ''Y''', r.tbl)
      using app.actor_id(), app.actor_kind(), p_reason, r.id;
    n := n + 1;
  end loop;
  return n;
end $$;

-- 최고마스터(service role) 전용: 복구 — 파일이 남아 있을 때만
create or replace function public.doc_restore(p_table text, p_id uuid)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not app.is_service() then raise exception 'FORBIDDEN' using errcode = '42501'; end if;
  if p_table not in ('contract_documents','signed_uploads','document_deliveries','seller_document_storage','vehicle_images') then
    raise exception 'BAD_TABLE';
  end if;
  execute format('update public.%I set save_status = ''Y'', deleted_by = null, deleted_by_kind = null, deleted_at = null,
                  delete_reason = null where id = $1 and save_status = ''N'' and purged_at is null', p_table) using p_id;
  if not found then raise exception 'NOT_RESTORABLE'; end if;
end $$;

-- ---------------------------------------------------------------------
-- 리뷰·공개 실적
-- ---------------------------------------------------------------------
create or replace function public.review_create(p_contract_id uuid, p_score int, p_text text default '')
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare c public.contracts%rowtype; v uuid;
begin
  perform app.require_role(array['user']);
  select * into c from public.contracts where id = p_contract_id and user_id = auth.uid()
     and status in ('verified','ended');
  if not found then raise exception 'NOT_ELIGIBLE'; end if;
  insert into public.reviews(contract_id, seller_id, user_id, score, text)
  values (c.id, c.seller_id, auth.uid(), p_score, coalesce(p_text, ''))
  returning id into v;
  return v;
end $$;

create or replace view public.seller_public_stats as
  select sp.user_id as seller_id,
         count(c.id) filter (where c.status in ('verified','ended'))::int as total_contracts,
         count(c.id) filter (where c.status in ('verified','ended')
                             and c.verified_at >= date_trunc('month', now()))::int as month_contracts,
         (select round(avg(r.score)::numeric, 1) from public.reviews r where r.seller_id = sp.user_id and not r.is_hidden) as avg_rating,
         (select count(*)::int from public.reviews r where r.seller_id = sp.user_id and not r.is_hidden) as review_count
  from public.seller_profiles sp
  left join public.contracts c on c.seller_id = sp.user_id
  group by sp.user_id;
grant select on public.seller_public_stats to anon, authenticated;

-- ---------------------------------------------------------------------
-- 보고서: 공개 설정(ops.report_visibility)이 허용한 항목만 계산
-- item: count | amount | per_seller | full
-- ---------------------------------------------------------------------
create or replace function app.report_allowed(p_item text, p_download boolean default false)
returns table (allowed boolean, period_start date, period_end date)
language sql stable security definer set search_path = ops, public, pg_temp as $$
  select case when p_download then rv.can_download else rv.can_view end, rv.period_start, rv.period_end
  from ops.report_visibility rv
  where rv.role = app.my_role() and rv.item in (p_item, 'full')
    and (rv.org_id = app.my_org() or rv.org_id is null)
  order by (rv.item = p_item) desc, rv.org_id nulls last
  limit 1
$$;

create or replace function public.report_contracts(p_from date, p_to date, p_item text default 'count')
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  v_role text := app.require_role(array['master','seller']);
  a record;
  v_from date; v_to date;
  res jsonb;
begin
  select * into a from app.report_allowed(p_item);
  if not coalesce(a.allowed, false) then raise exception 'REPORT_NOT_ALLOWED' using errcode = '42501'; end if;
  v_from := greatest(p_from, coalesce(a.period_start, p_from));
  v_to := least(p_to, coalesce(a.period_end, p_to));

  with c as (
    select * from public.contracts
    where status in ('verified','ended')
      and verified_at::date between v_from and v_to
      and (case when v_role = 'master' then org_id = app.my_org() else seller_id = auth.uid() end)
  )
  select case p_item
    when 'count' then jsonb_build_object('contract_count', (select count(*) from c))
    when 'amount' then jsonb_build_object('contract_count', (select count(*) from c),
                                          'contract_amount', (select coalesce(sum(total_amount), 0) from c))
    when 'per_seller' then (select coalesce(jsonb_agg(jsonb_build_object('seller_id', x.seller_id, 'name', x.name,
                                     'contract_count', x.n, 'contract_amount', x.amt)), '[]'::jsonb)
                            from (select c.seller_id, p.name, count(*) n, sum(c.total_amount) amt
                                  from c join public.profiles p on p.user_id = c.seller_id
                                  group by c.seller_id, p.name) x)
    when 'full' then (select coalesce(jsonb_agg(to_jsonb(c) - 'retention_hold'), '[]'::jsonb) from c)
  end into res;
  return jsonb_build_object('from', v_from, 'to', v_to, 'item', p_item, 'data', res);
end $$;

-- ---------------------------------------------------------------------
-- 일시정지 방지 ping (GitHub Actions가 3일마다 anon 키로 호출)
-- ---------------------------------------------------------------------
create or replace function public.ping() returns text
language sql stable as $$ select 'pong ' || now()::text $$;

-- ---------------------------------------------------------------------
-- 실행 권한
-- ---------------------------------------------------------------------
revoke all on all functions in schema public from public, anon, authenticated;
revoke all on all functions in schema ops from public, anon, authenticated;
grant execute on function public.validate_invite_code(text), public.search_vehicles(jsonb, text, int, int),
                          public.queue_public_view(uuid), public.ping()
  to anon, authenticated;
grant execute on function
  public.invite_seller(uuid, text, text), public.master_set_member_status(uuid, text),
  public.queue_join(uuid), public.queue_cancel(uuid), public.queue_my_position(uuid), public.seller_queue(uuid),
  public.queue_set_status(uuid, text, text, text),
  public.vehicle_approve(uuid, boolean, text), public.vehicle_set_hidden(uuid, boolean), public.vehicle_mark_sold(uuid),
  public.contract_create(uuid, jsonb), public.contract_cancel(uuid, text),
  public.contract_document_register(uuid, uuid, text, text, bigint, text, uuid, text),
  public.delivery_mark_downloaded(uuid),
  public.signed_upload_register(uuid, uuid, text[], int, text, bigint, text, text),
  public.signed_upload_review(uuid, boolean, text), public.contract_verify(uuid),
  public.doc_soft_delete(text, uuid, text), public.doc_user_hide(text, uuid),
  public.doc_bulk_preview(uuid, date, uuid), public.doc_bulk_soft_delete(uuid, date, uuid, text),
  public.review_create(uuid, int, text), public.report_contracts(date, date, text)
  to authenticated;
grant execute on all functions in schema public, ops, app to service_role;
