-- =====================================================================
-- 0800 푸시 알림용 기기 토큰 (FCM)
-- =====================================================================
create table public.device_tokens (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users(id),
  token text not null unique,
  platform text not null default 'android' check (platform in ('android','ios','web')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index on public.device_tokens (user_id);
create trigger touch_updated_at before update on public.device_tokens
  for each row execute function app.touch_updated_at();

alter table public.device_tokens enable row level security;
grant select, insert, delete on public.device_tokens to authenticated;
grant all on public.device_tokens to service_role;
create policy device_token_own on public.device_tokens for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- 앱이 로그인할 때마다 호출: 같은 토큰이 다른 계정에 있으면 옮김
create or replace function public.register_device_token(p_token text, p_platform text default 'android')
returns void language sql security definer set search_path = public, pg_temp as $$
  insert into public.device_tokens(user_id, token, platform) values (auth.uid(), p_token, coalesce(p_platform, 'android'))
  on conflict (token) do update set user_id = excluded.user_id, platform = excluded.platform, updated_at = now()
$$;
revoke all on function public.register_device_token(text, text) from public, anon;
grant execute on function public.register_device_token(text, text) to authenticated;
