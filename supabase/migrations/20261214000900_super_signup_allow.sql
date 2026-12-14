-- 대시보드(Authentication > Users > Add user)로 최고마스터 계정을 만들 수 있게 허용 목록 추가
-- 허용 목록에 있는 이메일은 휴대폰/초대코드 검사와 프로필 생성을 건너뜀 (SUPER MASTER는 profiles에 없음)
create table if not exists ops.super_signup_allow (
  email text primary key,
  created_at timestamptz not null default now()
);
revoke all on ops.super_signup_allow from public;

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
  if exists (select 1 from ops.super_signup_allow a where lower(a.email) = lower(new.email)) then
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
