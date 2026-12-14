-- =====================================================================
-- 0300 권한(GRANT)과 RLS
--   기본 거부. 표에 없는 접근은 막힘. 규칙이 있는 쓰기는 RPC(0400)로만.
--   SUPER MASTER는 public RLS에 등장하지 않음: Edge Function이 service role로 처리.
-- =====================================================================

-- 1) 기본 권한부터 모두 회수
revoke all on all tables in schema public from anon, authenticated;
revoke all on all functions in schema public from anon, authenticated, public;
revoke all on all functions in schema app from public;
alter default privileges in schema public revoke all on tables from anon, authenticated;
alter default privileges in schema public revoke execute on functions from anon, authenticated, public;
grant all on all tables in schema public to service_role;

-- RLS는 모든 public 테이블에 켬
do $$
declare r record;
begin
  for r in select tablename from pg_tables where schemaname = 'public' loop
    execute format('alter table public.%I enable row level security', r.tablename);
  end loop;
end $$;

-- 도우미 함수는 RLS 안에서 쓰이므로 실행 권한 필요
grant execute on function app.my_role(), app.my_org(), app.has_perm(text) to authenticated;

-- ---------------------------------------------------------------------
-- 2) 테이블별 GRANT (행 범위는 아래 정책이 정함)
-- ---------------------------------------------------------------------
grant select on public.organizations, public.teams, public.profiles, public.permissions,
               public.role_permissions, public.seller_profiles, public.doc_types,
               public.vehicle_categories, public.vehicles, public.vehicle_images,
               public.favorites, public.comparisons, public.inquiry_queue, public.inquiry_queue_history,
               public.contracts, public.contract_documents, public.signed_uploads,
               public.seller_document_storage, public.document_deliveries, public.reviews,
               public.audit_logs, public.notifications, public.invitations
  to authenticated;
-- 비로그인 둘러보기: 카탈로그만
grant select on public.vehicle_categories, public.vehicles, public.vehicle_images,
               public.seller_profiles, public.reviews
  to anon;

grant update (name, notification_settings) on public.profiles to authenticated;
grant insert, update (name, leader_id) on public.teams to authenticated;
grant insert, update (enabled) on public.role_permissions to authenticated;
grant update (career_years, specialties, intro, photo_path) on public.seller_profiles to authenticated;
grant insert, update (name, applies_to, requires_signature, max_file_kb, allowed_mime, is_default, sort_order, is_active)
  on public.doc_types to authenticated;
grant insert, update (category_id, title, year, mileage_km, fuel, accident_grade, monthly_price, deposit,
                      term_months, options, status)
  on public.vehicles to authenticated;
grant insert, update (doc_type_id, sort_order) on public.vehicle_images to authenticated;
grant insert, delete on public.favorites to authenticated;
grant insert, update (vehicle_ids), delete on public.comparisons to authenticated;
grant insert, update (folder, doc_type_id, name) on public.seller_document_storage to authenticated;
grant update (read_at) on public.notifications to authenticated;
-- 서류 4개 테이블 + 감사 로그는 DELETE 권한 없음 (소프트 삭제 RPC만)

-- ---------------------------------------------------------------------
-- 3) 정책
-- ---------------------------------------------------------------------
-- organizations / teams
create policy org_read on public.organizations for select to authenticated
  using (id = app.my_org());
create policy team_read on public.teams for select to authenticated
  using (org_id = app.my_org());
create policy team_master_insert on public.teams for insert to authenticated
  with check (app.my_role() = 'master' and org_id = app.my_org());
create policy team_master_update on public.teams for update to authenticated
  using (app.my_role() = 'master' and org_id = app.my_org())
  with check (org_id = app.my_org());

-- profiles: 본인 / MASTER는 자기 조직 소속
create policy profile_self on public.profiles for select to authenticated
  using (user_id = auth.uid());
create policy profile_master_org on public.profiles for select to authenticated
  using (app.my_role() = 'master' and org_id = app.my_org());
create policy profile_self_update on public.profiles for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- permissions
create policy perm_read on public.permissions for select to authenticated using (true);
create policy role_perm_read on public.role_permissions for select to authenticated
  using (org_id is null or org_id = app.my_org());
create policy role_perm_master_insert on public.role_permissions for insert to authenticated
  with check (app.my_role() = 'master' and org_id = app.my_org() and role = 'seller');
create policy role_perm_master_update on public.role_permissions for update to authenticated
  using (app.my_role() = 'master' and org_id = app.my_org() and role = 'seller')
  with check (org_id = app.my_org() and role = 'seller');

-- invitations: MASTER는 자기 조직 판매자 초대 내역만 읽음 (발급은 RPC)
create policy inv_master_read on public.invitations for select to authenticated
  using (app.my_role() = 'master' and org_id = app.my_org() and kind = 'seller');

-- seller_profiles: 공개 프로필
create policy seller_profile_read on public.seller_profiles for select to anon, authenticated using (true);
create policy seller_profile_update on public.seller_profiles for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- doc_types: 공통 + 자기 조직 전용
create policy doc_type_read on public.doc_types for select to authenticated
  using (org_id is null or org_id = app.my_org());
create policy doc_type_master_insert on public.doc_types for insert to authenticated
  with check (app.my_role() = 'master' and org_id = app.my_org());
create policy doc_type_master_update on public.doc_types for update to authenticated
  using (app.my_role() = 'master' and org_id = app.my_org())
  with check (org_id = app.my_org());

-- vehicle_categories
create policy category_read on public.vehicle_categories for select to anon, authenticated
  using (is_active);

-- vehicles
create policy vehicle_public_read on public.vehicles for select to anon, authenticated
  using (status in ('active','reserved'));
create policy vehicle_seller_read on public.vehicles for select to authenticated
  using (seller_id = auth.uid());
create policy vehicle_master_read on public.vehicles for select to authenticated
  using (app.my_role() = 'master' and org_id = app.my_org());
create policy vehicle_seller_insert on public.vehicles for insert to authenticated
  with check (app.my_role() = 'seller' and seller_id = auth.uid() and org_id = app.my_org()
              and status in ('draft','pending'));
create policy vehicle_seller_update on public.vehicles for update to authenticated
  using (seller_id = auth.uid() and status <> 'sold')
  with check (seller_id = auth.uid());

-- vehicle_images: 보이는 차량의 살아 있는 사진
create policy vimg_read on public.vehicle_images for select to anon, authenticated
  using (save_status = 'Y' and exists (select 1 from public.vehicles v where v.id = vehicle_id));
create policy vimg_seller_insert on public.vehicle_images for insert to authenticated
  with check (exists (select 1 from public.vehicles v where v.id = vehicle_id and v.seller_id = auth.uid()));
create policy vimg_seller_update on public.vehicle_images for update to authenticated
  using (save_status = 'Y' and exists (select 1 from public.vehicles v where v.id = vehicle_id and v.seller_id = auth.uid()));

-- favorites / comparisons: 본인 행 전체
create policy fav_own on public.favorites for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy cmp_own on public.comparisons for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- inquiry_queue (쓰기는 RPC)
create policy queue_user_read on public.inquiry_queue for select to authenticated
  using (user_id = auth.uid());
create policy queue_seller_read on public.inquiry_queue for select to authenticated
  using (seller_id = auth.uid());
create policy queue_master_read on public.inquiry_queue for select to authenticated
  using (app.my_role() = 'master'
         and exists (select 1 from public.vehicles v where v.id = vehicle_id and v.org_id = app.my_org()));

create policy qhist_user_read on public.inquiry_queue_history for select to authenticated
  using (exists (select 1 from public.inquiry_queue q where q.id = queue_id and q.user_id = auth.uid()));
create policy qhist_seller_read on public.inquiry_queue_history for select to authenticated
  using (exists (select 1 from public.vehicles v where v.id = vehicle_id and v.seller_id = auth.uid()));
create policy qhist_master_read on public.inquiry_queue_history for select to authenticated
  using (app.my_role() = 'master'
         and exists (select 1 from public.vehicles v where v.id = vehicle_id and v.org_id = app.my_org()));

-- contracts (쓰기는 RPC)
create policy contract_party_read on public.contracts for select to authenticated
  using (user_id = auth.uid() or seller_id = auth.uid());
create policy contract_master_read on public.contracts for select to authenticated
  using (app.my_role() = 'master' and org_id = app.my_org());

-- 계약 서류: 당사자만, 삭제(N)된 것은 안 보임. 고객은 숨긴 것도 안 보임. MASTER는 없음
create policy cdoc_user_read on public.contract_documents for select to authenticated
  using (save_status = 'Y' and user_hidden_at is null
         and exists (select 1 from public.contracts c where c.id = contract_id and c.user_id = auth.uid()));
create policy cdoc_seller_read on public.contract_documents for select to authenticated
  using (save_status = 'Y'
         and exists (select 1 from public.contracts c where c.id = contract_id and c.seller_id = auth.uid()));

create policy sup_user_read on public.signed_uploads for select to authenticated
  using (save_status = 'Y' and user_hidden_at is null and uploader_id = auth.uid());
create policy sup_seller_read on public.signed_uploads for select to authenticated
  using (save_status = 'Y'
         and exists (select 1 from public.contracts c where c.id = contract_id and c.seller_id = auth.uid()));

-- 판매자 개인 보관함: 본인만
create policy vault_own_read on public.seller_document_storage for select to authenticated
  using (seller_id = auth.uid() and save_status = 'Y');
create policy vault_own_insert on public.seller_document_storage for insert to authenticated
  with check (seller_id = auth.uid() and app.my_role() = 'seller');
create policy vault_own_update on public.seller_document_storage for update to authenticated
  using (seller_id = auth.uid() and save_status = 'Y') with check (seller_id = auth.uid());

-- 전달 서류
create policy deliv_user_read on public.document_deliveries for select to authenticated
  using (user_id = auth.uid() and save_status = 'Y' and user_hidden_at is null);
create policy deliv_seller_read on public.document_deliveries for select to authenticated
  using (seller_id = auth.uid() and save_status = 'Y');

-- reviews
create policy review_read on public.reviews for select to anon, authenticated using (not is_hidden);

-- audit_logs: MASTER는 자기 조직 대상 로그만. SUPER 행은 actor_kind = 'system', actor_id = null
create policy audit_master_read on public.audit_logs for select to authenticated
  using (app.my_role() = 'master' and org_id = app.my_org());

-- notifications
create policy notif_own_read on public.notifications for select to authenticated
  using (user_id = auth.uid());
create policy notif_own_update on public.notifications for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- ---------------------------------------------------------------------
-- 4) 판매자가 매물 상태를 승인 상태로 직접 바꾸지 못하게
-- ---------------------------------------------------------------------
-- 주의: security invoker여야 current_user로 직접 수정/RPC 수정을 구분할 수 있음
create or replace function app.vehicle_guard() returns trigger
language plpgsql set search_path = public, pg_temp as $$
begin
  -- RPC(security definer) 안에서 바뀌는 경우는 통과: 그때 current_user는 함수 소유자
  if app.is_service() or current_user not in ('anon','authenticated') then
    return new;
  end if;
  if tg_op = 'UPDATE' then
    if new.seller_id <> old.seller_id or new.org_id <> old.org_id then
      raise exception 'VEHICLE_OWNER_IMMUTABLE';
    end if;
    if new.status <> old.status and new.status not in ('draft','pending','hidden') then
      raise exception 'VEHICLE_STATUS_FORBIDDEN' using hint = '승인·판매 상태는 전용 기능으로만 바꿉니다';
    end if;
    -- 승인된 매물의 가격·조건을 고치면 다시 승인 대기
    if old.status = 'active' and new.status = 'active'
       and (new.monthly_price, new.deposit, new.term_months, new.category_id)
           is distinct from (old.monthly_price, old.deposit, old.term_months, old.category_id)
       and coalesce((app.setting('reapprove_on_price_change', 'false'))::boolean, false) then
      new.status := 'pending';
    end if;
  end if;
  return new;
end $$;
create trigger vehicle_guard before update on public.vehicles
  for each row execute function app.vehicle_guard();
grant execute on function app.is_service(), app.setting(text, jsonb) to authenticated;
