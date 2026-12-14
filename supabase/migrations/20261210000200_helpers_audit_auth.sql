-- =====================================================================
-- 0200 도우미 함수, 감사 로그, 가입 처리
-- =====================================================================

-- 현재 요청이 service role(=Edge Function, 최고마스터 작업, 예약 작업)인가
create or replace function app.is_service() returns boolean
language sql stable as $$
  -- security definer 안에서도 안전하도록 current_user가 아니라 JWT와 session_user로 판단
  --   PostgREST 요청: JWT role이 항상 있음 (anon/authenticated/service_role)
  --   pg_cron·마이그레이션: JWT 없음, session_user = postgres
  select coalesce(auth.jwt()->>'role', '') = 'service_role'
      or (coalesce(auth.jwt()->>'role', '') = '' and session_user in ('postgres','supabase_admin'))
$$;

create or replace function app.my_role() returns text
language sql stable security definer set search_path = public, pg_temp as $$
  select role from public.profiles where user_id = auth.uid() and status = 'active'
$$;

create or replace function app.my_org() returns uuid
language sql stable security definer set search_path = public, pg_temp as $$
  select org_id from public.profiles where user_id = auth.uid() and status = 'active'
$$;

-- 조직별 덮어쓰기 > 전체 기본값
create or replace function app.has_perm(p_key text) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce((
    select rp.enabled
    from public.profiles p
    join public.role_permissions rp
      on rp.role = p.role and rp.preset = p.preset and rp.permission_key = p_key
     and (rp.org_id = p.org_id or rp.org_id is null)
    where p.user_id = auth.uid() and p.status = 'active'
    order by rp.org_id nulls last
    limit 1), false)
$$;

-- 감사 로그용 행위자 구분. SUPER MASTER와 시스템은 모두 'system', actor_id 없음
create or replace function app.actor_kind() returns text
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce((select role from public.profiles where user_id = auth.uid()), 'system')
$$;

create or replace function app.actor_id() returns uuid
language sql stable security definer set search_path = public, pg_temp as $$
  select user_id from public.profiles where user_id = auth.uid()
$$;

create or replace function app.write_audit(
  p_action text, p_table text, p_target uuid, p_before jsonb, p_after jsonb, p_org uuid
) returns void
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  hdr jsonb := coalesce(nullif(current_setting('request.headers', true), '')::jsonb, '{}'::jsonb);
begin
  insert into public.audit_logs(actor_kind, actor_id, org_id, action, target_table, target_id, before, after, ip, user_agent)
  values (app.actor_kind(), app.actor_id(), p_org, p_action, p_table, p_target, p_before, p_after,
          split_part(coalesce(hdr->>'x-forwarded-for', ''), ',', 1), hdr->>'user-agent');
end $$;

-- 범용 감사 트리거. TG_ARGV[0] = 'org' 이면 행의 org_id를 기록, 'none' 이면 org 없음(ops 테이블)
create or replace function app.audit_trigger() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_before jsonb := case when tg_op in ('UPDATE','DELETE') then to_jsonb(old) end;
  v_after  jsonb := case when tg_op in ('INSERT','UPDATE') then to_jsonb(new) end;
  v_org uuid;
begin
  if tg_op = 'UPDATE' and v_before - 'updated_at' = v_after - 'updated_at' then
    return new;
  end if;
  if coalesce(tg_argv[0], 'org') = 'org' then
    v_org := coalesce(v_after->>'org_id', v_before->>'org_id')::uuid;
  end if;
  perform app.write_audit(lower(tg_op), tg_table_schema || '.' || tg_table_name,
                          coalesce(v_after->>'id', v_before->>'id', v_after->>'user_id', v_before->>'user_id')::uuid,
                          v_before, v_after, v_org);
  return coalesce(new, old);
end $$;

-- 계약 하위 테이블처럼 org_id가 없는 표는 계약의 org를 찾아 기록
create or replace function app.audit_contract_child() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_before jsonb := case when tg_op in ('UPDATE','DELETE') then to_jsonb(old) end;
  v_after  jsonb := case when tg_op in ('INSERT','UPDATE') then to_jsonb(new) end;
  v_org uuid;
begin
  if tg_op = 'UPDATE' and v_before - 'updated_at' = v_after - 'updated_at' then
    return new;
  end if;
  select org_id into v_org from public.contracts
   where id = coalesce(v_after->>'contract_id', v_before->>'contract_id')::uuid;
  perform app.write_audit(lower(tg_op), tg_table_schema || '.' || tg_table_name,
                          coalesce(v_after->>'id', v_before->>'id')::uuid, v_before, v_after, v_org);
  return coalesce(new, old);
end $$;

do $$
declare t text;
begin
  foreach t in array array['organizations','teams','profiles','role_permissions','invitations','doc_types',
                           'vehicles','contracts','vehicle_categories','reviews','seller_profiles']
  loop
    execute format('create trigger audit after insert or update or delete on public.%I for each row execute function app.audit_trigger(%L)', t, 'org');
  end loop;
  foreach t in array array['contract_documents','signed_uploads','document_deliveries']
  loop
    execute format('create trigger audit after insert or update or delete on public.%I for each row execute function app.audit_contract_child()', t);
  end loop;
  foreach t in array array['commission_rules','settlement_records','report_visibility','signup_policy',
                           'system_settings','document_retention','super_admins']
  loop
    execute format('create trigger audit after insert or update or delete on ops.%I for each row execute function app.audit_trigger(%L)', t, 'none');
  end loop;
end $$;

-- seller_document_storage는 판매자 개인 보관함: 삭제/수정만 기록 (조직 없음 → MASTER에게 안 보임)
create trigger audit after update or delete on public.seller_document_storage
  for each row execute function app.audit_trigger('none');

-- 감사 로그는 INSERT만. 수정·삭제는 service role도 불가
create or replace function app.audit_immutable() returns trigger
language plpgsql as $$
begin
  raise exception 'audit_logs is append-only';
end $$;
create trigger audit_immutable before update or delete on public.audit_logs
  for each row execute function app.audit_immutable();

-- ---------------------------------------------------------------------
-- 시스템 설정 읽기 도우미
-- ---------------------------------------------------------------------
create or replace function app.setting(p_key text, p_default jsonb default null) returns jsonb
language sql stable security definer set search_path = ops, pg_temp as $$
  select coalesce((select value from ops.system_settings where key = p_key), p_default)
$$;

create or replace function app.normalize_phone(p text) returns text
language sql immutable as $$ select regexp_replace(coalesce(p, ''), '\D', '', 'g') $$;

-- ---------------------------------------------------------------------
-- 알림 기록 (푸시 발송은 notify Edge Function이 notifications INSERT를 보고 처리)
-- ---------------------------------------------------------------------
create or replace function app.notify(p_user uuid, p_kind text, p_title text, p_body text, p_data jsonb default '{}')
returns void language sql security definer set search_path = public, pg_temp as $$
  insert into public.notifications(user_id, kind, title, body, data) values (p_user, p_kind, p_title, p_body, p_data)
$$;

-- ---------------------------------------------------------------------
-- 가입 처리: auth.users INSERT 시 profiles 생성
--   앱은 휴대폰 번호로 가입하지만 SMS 비용이 없도록 이메일 인증을 씁니다:
--   email = '{숫자만 휴대폰번호}@phone.carrent.local', 이메일 확인 끔.
--   raw_user_meta_data: { name, phone, invite_code? }
--   SUPER MASTER(app_metadata.is_super = true)는 profiles를 만들지 않음
-- ---------------------------------------------------------------------
create or replace function app.handle_new_user() returns trigger
language plpgsql security definer set search_path = public, ops, pg_temp as $$
declare
  v_meta jsonb := coalesce(new.raw_user_meta_data, '{}'::jsonb);
  v_phone text := app.normalize_phone(coalesce(v_meta->>'phone', new.phone, split_part(new.email, '@', 1)));
  v_code text := nullif(trim(v_meta->>'invite_code'), '');
  v_inv public.invitations%rowtype;
  v_mode text;
  v_role text := 'user';
begin
  if coalesce(new.raw_app_meta_data->>'is_super', 'false') = 'true' then
    return new;
  end if;
  if length(v_phone) < 10 then
    raise exception 'PHONE_REQUIRED' using hint = '휴대폰 번호가 필요합니다';
  end if;

  if v_code is not null then
    select * into v_inv from public.invitations
     where code = v_code and expires_at > now() and use_count < max_uses
     for update;
    if not found then
      raise exception 'INVITE_INVALID' using hint = '초대코드가 없거나 만료되었습니다';
    end if;
    if v_inv.target_phone is not null and app.normalize_phone(v_inv.target_phone) <> v_phone then
      raise exception 'INVITE_PHONE_MISMATCH';
    end if;
    v_role := case v_inv.kind when 'seller' then 'seller' when 'master' then 'master' else 'user' end;
    select mode into v_mode from ops.signup_policy where target = case when v_role = 'user' then 'user' else 'seller' end;
    if coalesce(v_mode, 'open') = 'closed' then
      raise exception 'SIGNUP_CLOSED';
    end if;
    update public.invitations
       set use_count = use_count + 1,
           used_by = case when max_uses = 1 then new.id else used_by end,
           used_at = now()
     where id = v_inv.id;
  else
    select mode into v_mode from ops.signup_policy where target = 'user';
    if coalesce(v_mode, 'open') <> 'open' then
      raise exception 'SIGNUP_INVITE_ONLY' using hint = '초대코드가 있어야 가입할 수 있습니다';
    end if;
  end if;

  insert into public.profiles(user_id, role, preset, org_id, team_id, name, phone)
  values (new.id, v_role, coalesce(v_inv.preset, 'normal'),
          case when v_role <> 'user' then v_inv.org_id end,
          case when v_role <> 'user' then v_inv.team_id end,
          coalesce(v_meta->>'name', ''), v_phone);

  if v_role = 'seller' then
    insert into public.seller_profiles(user_id, org_id) values (new.id, v_inv.org_id);
  elsif v_role = 'master' then
    update public.organizations set master_id = new.id where id = v_inv.org_id;
  end if;
  return new;
end $$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function app.handle_new_user();
