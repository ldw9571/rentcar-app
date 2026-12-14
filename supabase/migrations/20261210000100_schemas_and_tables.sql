-- =====================================================================
-- 0100 스키마와 테이블
--   public : 앱·마스터 웹이 RLS를 거쳐 읽는 데이터
--   ops    : 최고마스터 전용. PostgREST에 노출하지 않음 (API 설정의 Exposed schemas에 넣지 말 것)
--   app    : 내부 도우미 함수 (노출 안 함)
-- 금액은 원 단위 bigint
-- =====================================================================
create extension if not exists pgcrypto with schema extensions;

create schema if not exists ops;
create schema if not exists app;
revoke all on schema ops from public, anon, authenticated;
revoke all on schema app from public, anon;
grant usage on schema app to authenticated;
grant usage on schema ops, app to service_role;

-- updated_at 자동 갱신
create or replace function app.touch_updated_at() returns trigger
language plpgsql as $$
begin
  new.updated_at := now();
  return new;
end $$;

-- ---------------------------------------------------------------------
-- 사용자·조직·권한
-- ---------------------------------------------------------------------
create table public.organizations (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  master_id uuid,                                   -- profiles.user_id (아래에서 FK)
  can_invite_sellers boolean not null default false,
  status text not null default 'active' check (status in ('active','suspended')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.teams (
  id uuid primary key default gen_random_uuid(),
  org_id uuid not null references public.organizations(id),
  name text not null,
  leader_id uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- SUPER MASTER는 이 테이블에 절대 들어오지 않음 (ops.super_admins에만 존재)
create table public.profiles (
  user_id uuid primary key references auth.users(id) on delete restrict,
  role text not null default 'user' check (role in ('master','seller','user')),
  preset text not null default 'normal' check (preset in ('normal','leader')),
  org_id uuid references public.organizations(id),
  team_id uuid references public.teams(id),
  name text not null default '',
  phone text not null unique,
  status text not null default 'active' check (status in ('active','suspended','withdrawn')),
  notification_settings jsonb not null default '{"push":true,"price_change":true,"queue":true}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint seller_master_need_org check (role = 'user' or org_id is not null)
);
create index on public.profiles (org_id);

alter table public.organizations
  add constraint organizations_master_fk foreign key (master_id) references public.profiles(user_id);
alter table public.teams
  add constraint teams_leader_fk foreign key (leader_id) references public.profiles(user_id);

create table public.permissions (
  key text primary key,
  description text not null default ''
);

create table public.role_permissions (
  id uuid primary key default gen_random_uuid(),
  role text not null check (role in ('master','seller')),
  preset text not null default 'normal' check (preset in ('normal','leader')),
  permission_key text not null references public.permissions(key),
  org_id uuid references public.organizations(id),  -- null = 전체 기본값
  enabled boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index role_permissions_uniq
  on public.role_permissions (role, preset, permission_key, coalesce(org_id, '00000000-0000-0000-0000-000000000000'::uuid));

create table public.invitations (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('seller','master','user_code')),
  code text not null unique default encode(extensions.gen_random_bytes(9), 'hex'),
  org_id uuid references public.organizations(id),
  team_id uuid references public.teams(id),
  preset text not null default 'normal' check (preset in ('normal','leader')),
  target_phone text,
  max_uses int not null default 1,           -- user_code는 여러 번 쓸 수 있음
  use_count int not null default 0,
  expires_at timestamptz not null default now() + interval '72 hours',
  used_by uuid references auth.users(id),
  used_at timestamptz,
  created_by uuid,                           -- SUPER가 만들면 null
  created_by_kind text not null default 'system' check (created_by_kind in ('system','master')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.seller_profiles (
  user_id uuid primary key references public.profiles(user_id),
  org_id uuid not null references public.organizations(id),
  career_years int not null default 0,
  specialties text[] not null default '{}',
  intro text not null default '',
  photo_path text,
  is_verified boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- 서류·이미지 구분값 (관리자가 화면에서 관리)
-- ---------------------------------------------------------------------
create table public.doc_types (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  applies_to text[] not null check (applies_to <@ array['contract_doc','signed_upload','seller_vault','vehicle_image']),
  org_id uuid references public.organizations(id),  -- null = 전체 공통
  requires_signature boolean not null default false,
  max_file_kb int,
  allowed_mime text[],
  is_default boolean not null default false,
  sort_order int not null default 0,
  is_active boolean not null default true,
  created_by_kind text not null default 'system' check (created_by_kind in ('system','master')),
  created_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- 차량·매물
-- ---------------------------------------------------------------------
create table public.vehicle_categories (
  id uuid primary key default gen_random_uuid(),
  parent_id uuid references public.vehicle_categories(id),
  level smallint not null check (level in (1,2,3)),
  name text not null,
  sort_order int not null default 0,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint category_parent_level check ((level = 1 and parent_id is null) or (level > 1 and parent_id is not null))
);

create table public.vehicles (
  id uuid primary key default gen_random_uuid(),
  seller_id uuid not null references public.profiles(user_id),
  org_id uuid not null references public.organizations(id),
  category_id uuid not null references public.vehicle_categories(id),
  title text not null,
  year int,
  mileage_km int,
  fuel text check (fuel in ('gasoline','diesel','hybrid','electric','lpg','hydrogen')),
  accident_grade text,
  monthly_price bigint not null check (monthly_price >= 0),
  deposit bigint not null default 0 check (deposit >= 0),
  term_months int not null check (term_months > 0),
  options jsonb not null default '{}'::jsonb,
  status text not null default 'draft' check (status in ('draft','pending','active','reserved','sold','hidden')),
  reject_reason text,
  approved_by uuid references public.profiles(user_id),
  approved_at timestamptz,
  sold_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index on public.vehicles (status, category_id);
create index on public.vehicles (seller_id);
create index on public.vehicles (org_id);

-- 서류 소프트 삭제 공통 컬럼을 쓰는 테이블들 (vehicle_images 포함)
create table public.vehicle_images (
  id uuid primary key default gen_random_uuid(),
  vehicle_id uuid not null references public.vehicles(id),
  doc_type_id uuid references public.doc_types(id),
  path text,
  thumb_path text,
  sort_order int not null default 0,
  size_bytes int,
  save_status char(1) not null default 'Y' check (save_status in ('Y','N')),
  deleted_by uuid,
  deleted_by_kind text check (deleted_by_kind in ('system','master','seller','user')),
  deleted_at timestamptz,
  delete_reason text,
  purged_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index on public.vehicle_images (vehicle_id) where save_status = 'Y';

create table public.favorites (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references public.profiles(user_id),
  vehicle_id uuid not null references public.vehicles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (user_id, vehicle_id)
);

create table public.comparisons (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null unique default auth.uid() references public.profiles(user_id),
  vehicle_ids uuid[] not null default '{}' check (cardinality(vehicle_ids) <= 3),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- 문의 대기열
-- ---------------------------------------------------------------------
create table public.inquiry_queue (
  id uuid primary key default gen_random_uuid(),
  vehicle_id uuid not null references public.vehicles(id),
  user_id uuid not null references public.profiles(user_id),
  seller_id uuid not null references public.profiles(user_id),
  position int,                     -- 대기 중일 때만 값이 있음 (1 = 맨 앞)
  status text not null default 'waiting'
    check (status in ('waiting','consulting','contracting','completed','gave_up','skipped','cancelled','closed')),
  last_contact_at timestamptz,
  no_response_flag boolean not null default false,
  memo text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
-- 한 차량에 한 번만 대기
create unique index inquiry_queue_one_active
  on public.inquiry_queue (vehicle_id, user_id)
  where status in ('waiting','consulting','contracting');
create index on public.inquiry_queue (vehicle_id, position) where position is not null;
create index on public.inquiry_queue (seller_id, status);

create table public.inquiry_queue_history (
  id uuid primary key default gen_random_uuid(),
  queue_id uuid not null references public.inquiry_queue(id),
  vehicle_id uuid not null references public.vehicles(id),
  from_status text,
  to_status text,
  from_position int,
  to_position int,
  actor_kind text not null check (actor_kind in ('system','master','seller','user')),
  actor_id uuid,
  reason text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index on public.inquiry_queue_history (queue_id);
create index on public.inquiry_queue_history (vehicle_id);

-- ---------------------------------------------------------------------
-- 계약·서류
-- ---------------------------------------------------------------------
create table public.contracts (
  id uuid primary key default gen_random_uuid(),
  vehicle_id uuid not null references public.vehicles(id),
  seller_id uuid not null references public.profiles(user_id),
  org_id uuid not null references public.organizations(id),
  user_id uuid not null references public.profiles(user_id),
  queue_id uuid references public.inquiry_queue(id),
  monthly_price bigint not null,
  deposit bigint not null default 0,
  term_months int not null,
  total_amount bigint not null,
  status text not null default 'draft'
    check (status in ('draft','sent','signed_uploaded','verified','ended','cancelled')),
  started_at date,
  ends_at date,
  ended_at timestamptz,
  retention_hold boolean not null default false,
  sent_at timestamptz,
  signed_uploaded_at timestamptz,
  verified_at timestamptz,
  cancelled_at timestamptz,
  cancel_reason text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index on public.contracts (seller_id, status);
create index on public.contracts (user_id);
create index on public.contracts (org_id, status);

-- 소프트 삭제 공통 컬럼:
--   save_status 'Y'/'N', deleted_by, deleted_by_kind, deleted_at, delete_reason, purged_at
-- 고객 숨기기(자기 문서함에서만): user_hidden_at
create table public.contract_documents (
  id uuid primary key default gen_random_uuid(),
  contract_id uuid not null references public.contracts(id),
  doc_type_id uuid references public.doc_types(id),
  source_doc_id uuid,                -- seller_document_storage.id
  name text not null default '',
  file_path text,                    -- contract-docs 버킷 경로, purge 후 null
  size_bytes bigint,
  sha256 text,
  requires_signature boolean not null default false,
  version int not null default 1,
  user_hidden_at timestamptz,
  save_status char(1) not null default 'Y' check (save_status in ('Y','N')),
  deleted_by uuid,
  deleted_by_kind text check (deleted_by_kind in ('system','master','seller','user')),
  deleted_at timestamptz,
  delete_reason text,
  purged_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index on public.contract_documents (contract_id);

create table public.signed_uploads (
  id uuid primary key default gen_random_uuid(),
  contract_id uuid not null references public.contracts(id),
  document_id uuid references public.contract_documents(id),
  doc_type_id uuid references public.doc_types(id),
  uploader_id uuid not null references public.profiles(user_id),
  file_paths text[] not null default '{}',
  page_count int not null default 1,
  mime text,
  size_bytes bigint,
  sha256 text,
  device_info text,
  review_status text not null default 'pending' check (review_status in ('pending','accepted','rejected')),
  reviewed_by uuid references public.profiles(user_id),
  reviewed_at timestamptz,
  reject_reason text,
  user_hidden_at timestamptz,
  save_status char(1) not null default 'Y' check (save_status in ('Y','N')),
  deleted_by uuid,
  deleted_by_kind text check (deleted_by_kind in ('system','master','seller','user')),
  deleted_at timestamptz,
  delete_reason text,
  purged_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index on public.signed_uploads (contract_id);

create table public.seller_document_storage (
  id uuid primary key default gen_random_uuid(),
  seller_id uuid not null default auth.uid() references public.profiles(user_id),
  folder text not null default '기본',
  doc_type_id uuid references public.doc_types(id),
  name text not null,
  file_path text,
  mime text,
  size_bytes bigint not null default 0,
  sha256 text,
  save_status char(1) not null default 'Y' check (save_status in ('Y','N')),
  deleted_by uuid,
  deleted_by_kind text check (deleted_by_kind in ('system','master','seller','user')),
  deleted_at timestamptz,
  delete_reason text,
  purged_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index on public.seller_document_storage (seller_id) where save_status = 'Y';

create table public.document_deliveries (
  id uuid primary key default gen_random_uuid(),
  seller_doc_id uuid references public.seller_document_storage(id),
  contract_document_id uuid references public.contract_documents(id),
  seller_id uuid not null references public.profiles(user_id),
  user_id uuid not null references public.profiles(user_id),
  contract_id uuid references public.contracts(id),
  purpose text not null default 'view' check (purpose in ('sign','view')),
  status text not null default 'sent' check (status in ('sent','downloaded','uploaded','accepted')),
  downloaded_at timestamptz,
  user_hidden_at timestamptz,
  save_status char(1) not null default 'Y' check (save_status in ('Y','N')),
  deleted_by uuid,
  deleted_by_kind text check (deleted_by_kind in ('system','master','seller','user')),
  deleted_at timestamptz,
  delete_reason text,
  purged_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index on public.document_deliveries (user_id);
create index on public.document_deliveries (seller_id);
create index on public.document_deliveries (contract_id);

create table public.reviews (
  id uuid primary key default gen_random_uuid(),
  contract_id uuid not null unique references public.contracts(id),
  seller_id uuid not null references public.profiles(user_id),
  user_id uuid not null references public.profiles(user_id),
  score smallint not null check (score between 1 and 5),
  text text not null default '',
  is_hidden boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index on public.reviews (seller_id) where not is_hidden;

-- ---------------------------------------------------------------------
-- 감사 로그·알림 (public)
-- ---------------------------------------------------------------------
create table public.audit_logs (
  id uuid primary key default gen_random_uuid(),
  actor_kind text not null check (actor_kind in ('system','master','seller','user')),
  actor_id uuid,                 -- SUPER MASTER 행이면 항상 null
  org_id uuid,                   -- 대상의 조직 (MASTER 조회 범위)
  action text not null,
  target_table text,
  target_id uuid,
  before jsonb,
  after jsonb,
  ip text,
  user_agent text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index on public.audit_logs (org_id, created_at desc);
create index on public.audit_logs (target_table, target_id);

create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id),
  kind text not null,
  title text not null,
  body text not null default '',
  data jsonb not null default '{}'::jsonb,
  read_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index on public.notifications (user_id, created_at desc);

-- =====================================================================
-- ops 스키마 (최고마스터 전용)
-- =====================================================================
create table ops.super_admins (
  user_id uuid primary key references auth.users(id),
  mfa_required boolean not null default true,
  last_login_at timestamptz,
  allowed_ips text[] not null default '{}',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
-- 단 1행
create unique index super_admins_single on ops.super_admins ((true));

create table ops.commission_rules (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  calc_type text not null check (calc_type in ('percent','flat','tiered')),
  base text not null default 'total_amount' check (base in ('monthly_price','total_amount','first_month')),
  rate_bp int,
  flat_amount bigint,
  tiers jsonb,
  min_amount bigint,
  max_amount bigint,
  category_id uuid references public.vehicle_categories(id),
  org_id uuid references public.organizations(id),
  term_min int,
  term_max int,
  valid_from date not null default current_date,
  valid_to date,
  priority int not null default 0,
  payer text not null default 'org' check (payer in ('seller','org','customer')),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint rule_shape check (
    (calc_type = 'percent' and rate_bp is not null) or
    (calc_type = 'flat' and flat_amount is not null) or
    (calc_type = 'tiered' and tiers is not null))
);

create table ops.settlement_records (
  id uuid primary key default gen_random_uuid(),
  contract_id uuid not null unique references public.contracts(id),
  rule_id uuid references ops.commission_rules(id),
  rule_snapshot jsonb not null,
  base_amount bigint not null,
  commission_amount bigint not null,
  status text not null default 'expected' check (status in ('expected','confirmed','paid','void')),
  confirmed_at timestamptz,
  paid_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table ops.monthly_statistics (
  id uuid primary key default gen_random_uuid(),
  ym char(7) not null,                       -- 'YYYY-MM'
  org_id uuid,
  seller_id uuid,
  category_id uuid,
  contract_count int not null default 0,
  contract_amount bigint not null default 0,
  commission_amount bigint not null default 0,
  inquiry_count int not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index monthly_statistics_uniq on ops.monthly_statistics
  (ym, coalesce(org_id, '00000000-0000-0000-0000-000000000000'::uuid),
       coalesce(seller_id, '00000000-0000-0000-0000-000000000000'::uuid),
       coalesce(category_id, '00000000-0000-0000-0000-000000000000'::uuid));

create table ops.report_visibility (
  id uuid primary key default gen_random_uuid(),
  role text not null check (role in ('master','seller')),
  item text not null check (item in ('count','amount','per_seller','full')),
  can_view boolean not null default false,
  can_download boolean not null default false,
  period_start date,
  period_end date,
  org_id uuid references public.organizations(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create unique index report_visibility_uniq on ops.report_visibility
  (role, item, coalesce(org_id, '00000000-0000-0000-0000-000000000000'::uuid));

create table ops.signup_policy (
  target text primary key check (target in ('user','seller')),
  mode text not null default 'open' check (mode in ('open','invite_only','closed')),
  require_identity boolean not null default false,
  updated_at timestamptz not null default now()
);

create table ops.system_settings (
  key text primary key,
  value jsonb not null,
  updated_at timestamptz not null default now()
);

create table ops.document_retention (
  id uuid primary key default gen_random_uuid(),
  doc_type_id uuid references public.doc_types(id),   -- null = 기본 규칙
  basis text not null default 'ended_at' check (basis in ('ended_at','verified_at','cancelled_at','vehicle_sold_at')),
  unit text not null default 'month' check (unit in ('day','month')),
  amount int not null check (amount > 0),
  category_id uuid references public.vehicle_categories(id),
  org_id uuid references public.organizations(id),
  notify_days_before int not null default 7,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- ops는 어떤 클라이언트 역할에도 열지 않음
revoke all on all tables in schema ops from public, anon, authenticated;
grant all on all tables in schema ops to service_role;

-- updated_at 트리거 일괄 부착
do $$
declare r record;
begin
  for r in
    select table_schema, table_name from information_schema.columns
    where column_name = 'updated_at' and table_schema in ('public','ops')
      and table_name in (select table_name from information_schema.tables t
                         where t.table_schema = columns.table_schema and t.table_type = 'BASE TABLE')
  loop
    execute format('create trigger touch_updated_at before update on %I.%I for each row execute function app.touch_updated_at()',
                   r.table_schema, r.table_name);
  end loop;
end $$;
