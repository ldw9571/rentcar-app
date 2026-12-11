-- =====================================================================
-- 0700 운영에 필요한 기본값 (관리자가 이후 화면에서 바꿈)
-- =====================================================================
insert into public.permissions(key, description) values
  ('listing.create',  '매물 등록'),
  ('listing.approve', '매물 승인·반려'),
  ('queue.manage',    '대기 고객 상태 변경'),
  ('docs.send',       '고객에게 서류 전달'),
  ('report.view',     '보고서 보기'),
  ('seller.invite',   '판매자 초대'),
  ('team.manage',     '팀 관리'),
  ('docs.delete',     '끝난 계약 서류 삭제')
on conflict (key) do nothing;

insert into public.role_permissions(role, preset, permission_key) values
  ('seller','normal','listing.create'), ('seller','normal','queue.manage'), ('seller','normal','docs.send'),
  ('seller','leader','listing.create'), ('seller','leader','queue.manage'), ('seller','leader','docs.send'),
  ('seller','leader','report.view'),
  ('master','normal','listing.approve'), ('master','normal','report.view'), ('master','normal','seller.invite'),
  ('master','normal','team.manage'), ('master','normal','docs.delete')
on conflict do nothing;

-- 처음 넣어 둘 구분값
insert into public.doc_types(name, applies_to, requires_signature, is_default, sort_order, allowed_mime, max_file_kb) values
  ('계약서',     array['contract_doc','seller_vault'], true,  true,  10, array['application/pdf'], 5120),
  ('견적서',     array['contract_doc','seller_vault'], false, false, 20, array['application/pdf'], 5120),
  ('차량 안내문', array['contract_doc','seller_vault'], false, false, 30, array['application/pdf'], 5120),
  ('서명본',     array['signed_upload'],               false, true,  40, array['application/pdf','image/jpeg'], 3072),
  ('기타 서류',   array['contract_doc','seller_vault','signed_upload'], false, false, 50,
                 array['application/pdf','image/jpeg','image/webp','image/png'], 5120),
  ('차량 외관',   array['vehicle_image'], false, true,  60, array['image/webp','image/jpeg'], 1024),
  ('차량 내부',   array['vehicle_image'], false, false, 70, array['image/webp','image/jpeg'], 1024);

insert into ops.signup_policy(target, mode) values ('user','open'), ('seller','invite_only')
on conflict (target) do nothing;

insert into ops.system_settings(key, value) values
  ('queue_no_response_hours', '48'),
  ('invite_expire_hours', '72'),
  ('default_commission', '{"calc_type":"percent","rate_bp":0,"base":"total_amount","payer":"org"}'),
  ('signed_upload_max_pages', '5'),
  ('signed_upload_max_kb_per_page', '500'),
  ('vehicle_images_max', '8'),
  ('seller_vault_max_mb', '10'),
  ('storage_warn_percent', '80'),
  ('reapprove_on_price_change', 'false'),
  ('notice', '""')
on conflict (key) do nothing;

-- 기본 보관 규칙: 계약 종료 후 12개월, 차량 사진은 판매 후 3개월
insert into ops.document_retention(doc_type_id, basis, unit, amount) values (null, 'ended_at', 'month', 12);
insert into ops.document_retention(doc_type_id, basis, unit, amount)
  select id, 'vehicle_sold_at', 'month', 3 from public.doc_types where 'vehicle_image' = any(applies_to);
insert into ops.document_retention(doc_type_id, basis, unit, amount)
  select id, 'ended_at', 'month', 1 from public.doc_types where name = '견적서';

-- 보고서 공개: 기본은 모두 꺼짐 (최고마스터가 켬)
insert into ops.report_visibility(role, item) values
  ('master','count'), ('master','amount'), ('master','per_seller'), ('master','full'),
  ('seller','count'), ('seller','amount'), ('seller','per_seller'), ('seller','full');

-- 차량 카테고리 (대 > 중 > 소)
do $$
declare dom uuid; imp uuid; ev uuid; x uuid;
begin
  insert into public.vehicle_categories(level, name, sort_order) values (1, '국산', 1) returning id into dom;
  insert into public.vehicle_categories(level, name, sort_order) values (1, '수입', 2) returning id into imp;
  insert into public.vehicle_categories(level, name, sort_order) values (1, '전기차', 3) returning id into ev;

  insert into public.vehicle_categories(parent_id, level, name, sort_order) values (dom, 2, 'SUV', 1) returning id into x;
  insert into public.vehicle_categories(parent_id, level, name, sort_order) values (x, 3, '소형', 1), (x, 3, '중형', 2), (x, 3, '대형', 3);
  insert into public.vehicle_categories(parent_id, level, name, sort_order) values (dom, 2, '세단', 2) returning id into x;
  insert into public.vehicle_categories(parent_id, level, name, sort_order) values (x, 3, '준중형', 1), (x, 3, '중형', 2), (x, 3, '대형', 3);
  insert into public.vehicle_categories(parent_id, level, name, sort_order) values (dom, 2, 'RV', 3) returning id into x;
  insert into public.vehicle_categories(parent_id, level, name, sort_order) values (x, 3, '미니밴', 1);

  insert into public.vehicle_categories(parent_id, level, name, sort_order) values (imp, 2, 'SUV', 1) returning id into x;
  insert into public.vehicle_categories(parent_id, level, name, sort_order) values (x, 3, '중형', 1), (x, 3, '대형', 2);
  insert into public.vehicle_categories(parent_id, level, name, sort_order) values (imp, 2, '세단', 2) returning id into x;
  insert into public.vehicle_categories(parent_id, level, name, sort_order) values (x, 3, '중형', 1), (x, 3, '대형', 2);

  insert into public.vehicle_categories(parent_id, level, name, sort_order) values (ev, 2, 'SUV', 1) returning id into x;
  insert into public.vehicle_categories(parent_id, level, name, sort_order) values (x, 3, '중형', 1);
  insert into public.vehicle_categories(parent_id, level, name, sort_order) values (ev, 2, '세단', 2) returning id into x;
  insert into public.vehicle_categories(parent_id, level, name, sort_order) values (x, 3, '중형', 1);
end $$;
