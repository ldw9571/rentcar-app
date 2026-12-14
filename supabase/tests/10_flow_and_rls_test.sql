-- 로컬 테스트: 전체 흐름 + RLS 침투 시도
-- 실행: psql -v ON_ERROR_STOP=1 -d carrent_test -f supabase/tests/10_flow_and_rls_test.sql
\set QUIET on
\pset tuples_only on
\pset format unaligned

create schema if not exists t;
create or replace function t.ok(cond boolean, msg text) returns void language plpgsql as $$
begin
  if not coalesce(cond, false) then raise exception 'TEST FAILED: %', msg; end if;
  raise notice 'PASS: %', msg;
end $$;
-- 에러가 나야 통과
create or replace function t.fails(sql text, expect text, msg text) returns void language plpgsql as $$
begin
  begin
    execute sql;
  exception when others then
    if sqlerrm ilike '%' || expect || '%' then raise notice 'PASS: %', msg; return; end if;
    raise exception 'TEST FAILED: % (got: %)', msg, sqlerrm;
  end;
  raise exception 'TEST FAILED: % (no error)', msg;
end $$;
grant usage on schema t to anon, authenticated;
grant execute on all functions in schema t to anon, authenticated;

-- ---------- 준비 (service / postgres) ----------
insert into auth.users(id, email, raw_app_meta_data) values
  ('00000000-0000-0000-0000-00000000005a', 'super@ops.local', '{"is_super":true}');
insert into ops.super_admins(user_id) values ('00000000-0000-0000-0000-00000000005a');

insert into public.organizations(id, name, can_invite_sellers) values
  ('10000000-0000-0000-0000-000000000001', '서울 오토', true),
  ('10000000-0000-0000-0000-000000000002', '부산 렌트', false);
insert into public.invitations(kind, code, org_id) values
  ('master', 'MASTER1', '10000000-0000-0000-0000-000000000001'),
  ('master', 'MASTER2', '10000000-0000-0000-0000-000000000002');

insert into auth.users(id, email, raw_user_meta_data) values
  ('20000000-0000-0000-0000-000000000001', '01011110001@phone.carrent.local', '{"name":"김마스터","phone":"010-1111-0001","invite_code":"MASTER1"}'),
  ('20000000-0000-0000-0000-000000000002', '01011110002@phone.carrent.local', '{"name":"박마스터","phone":"010-1111-0002","invite_code":"MASTER2"}'),
  ('40000000-0000-0000-0000-000000000001', '01033330001@phone.carrent.local', '{"name":"홍길동","phone":"010-3333-0001"}'),
  ('40000000-0000-0000-0000-000000000002', '01033330002@phone.carrent.local', '{"name":"이영희","phone":"010-3333-0002"}');

select t.ok((select count(*) from public.profiles where user_id = '00000000-0000-0000-0000-00000000005a') = 0,
            'SUPER MASTER는 profiles에 없음');
select t.ok((select role from public.profiles where user_id = '20000000-0000-0000-0000-000000000001') = 'master', '마스터 초대 가입');
select t.ok((select master_id from public.organizations where id = '10000000-0000-0000-0000-000000000001')
            = '20000000-0000-0000-0000-000000000001', '조직 master_id 연결');
select t.ok((select role from public.profiles where user_id = '40000000-0000-0000-0000-000000000001') = 'user', '고객 자유 가입');

-- ---------- MASTER: 판매자 초대 ----------
select set_config('request.jwt.claims', '{"sub":"20000000-0000-0000-0000-000000000001","role":"authenticated"}', false);
set role authenticated;
select code from public.invite_seller(null, 'normal', null) \gset
reset role;
insert into auth.users(id, email, raw_user_meta_data) values
  ('30000000-0000-0000-0000-000000000001', '01022220001@phone.carrent.local',
   json_build_object('name','최판매','phone','010-2222-0001','invite_code', :'code')::jsonb);
select t.ok((select role || ':' || org_id from public.profiles where user_id = '30000000-0000-0000-0000-000000000001')
            = 'seller:10000000-0000-0000-0000-000000000001', '판매자 초대 가입, 조직 자동 배정');
select t.fails($$insert into auth.users(email, raw_user_meta_data) values ('x@x', '{"phone":"01099998888","invite_code":"$$ || :'code' || $$"}')$$,
               'INVITE_INVALID', '쓴 초대코드 재사용 차단');

-- 박마스터(조직2)는 초대 권한 없음
select set_config('request.jwt.claims', '{"sub":"20000000-0000-0000-0000-000000000002","role":"authenticated"}', false);
set role authenticated;
select t.fails('select * from public.invite_seller()', 'INVITE_NOT_ALLOWED', 'can_invite_sellers 꺼진 조직은 초대 불가');
reset role;

-- ---------- SELLER: 매물 등록 ----------
select id as cat from public.vehicle_categories where level = 3 and name = '대형'
  and parent_id = (select id from public.vehicle_categories where level = 2 and name = 'SUV'
                   and parent_id = (select id from public.vehicle_categories where name = '국산')) \gset
select set_config('request.jwt.claims', '{"sub":"30000000-0000-0000-0000-000000000001","role":"authenticated"}', false);
set role authenticated;
insert into public.vehicles(seller_id, org_id, category_id, title, monthly_price, deposit, term_months, status)
values (auth.uid(), app.my_org(), :'cat', '2024 GV80 3.5T AWD', 956900, 0, 48, 'pending') returning id as vid \gset
select t.fails(format('update public.vehicles set status = %L where id = %L', 'active', :'vid'),
               'VEHICLE_STATUS_FORBIDDEN', '판매자가 직접 승인 상태로 못 바꿈');
select t.fails(format('insert into public.vehicles(seller_id, org_id, category_id, title, monthly_price, term_months, status) values (auth.uid(), %L, %L, %L, 1, 1, %L)',
               '10000000-0000-0000-0000-000000000002', :'cat', 'x', 'pending'), 'row-level security', '다른 조직으로 매물 등록 불가');
reset role;

-- 고객은 승인 전 매물을 못 봄
select set_config('request.jwt.claims', '{"sub":"40000000-0000-0000-0000-000000000001","role":"authenticated"}', false);
set role authenticated;
select t.ok((select count(*) from public.vehicles) = 0, '승인 전 매물은 고객에게 안 보임');
reset role;

-- 다른 조직 마스터는 승인 불가, 우리 조직 마스터는 승인
select set_config('request.jwt.claims', '{"sub":"20000000-0000-0000-0000-000000000002","role":"authenticated"}', false);
set role authenticated;
select t.fails(format('select public.vehicle_approve(%L, true)', :'vid'), 'NOT_FOUND', '다른 조직 마스터는 승인 불가');
select t.ok((select count(*) from public.vehicles) = 0, '다른 조직 매물 안 보임');
reset role;
select set_config('request.jwt.claims', '{"sub":"20000000-0000-0000-0000-000000000001","role":"authenticated"}', false);
set role authenticated;
select public.vehicle_approve(:'vid', true);
reset role;

-- ---------- 대기열 ----------
select set_config('request.jwt.claims', '{"sub":"40000000-0000-0000-0000-000000000001","role":"authenticated"}', false);
set role authenticated;
select t.ok((select count(*) from public.search_vehicles('{}', 'popular', 0, 20)) = 1, '검색에 승인 매물 노출');
select t.ok((select count(*) from public.search_vehicles(json_build_object('category_id',
  (select id from public.vehicle_categories where name = '국산'))::jsonb)) = 1, '대분류로 검색하면 하위 포함');
select queue_id as q1 from public.queue_join(:'vid') \gset
select t.fails(format('select public.queue_join(%L)', :'vid'), 'ALREADY_IN_QUEUE', '같은 차량 중복 대기 차단');
reset role;
select set_config('request.jwt.claims', '{"sub":"40000000-0000-0000-0000-000000000002","role":"authenticated"}', false);
set role authenticated;
select queue_id as q2 from public.queue_join(:'vid') \gset
select t.ok((select my_position from public.queue_my_position(:'vid')) = 2, '두 번째 고객 순번 2');
select t.ok((select count(*) from public.inquiry_queue) = 1, '고객은 자기 대기 행만 봄');
select t.ok((select count(*) from public.queue_public_view(:'vid')) = 2, '익명 대기 현황 2명');
select t.ok((select count(*) from public.profiles) = 1, '고객은 본인 프로필만');
reset role;

select set_config('request.jwt.claims', '{"sub":"30000000-0000-0000-0000-000000000001","role":"authenticated"}', false);
set role authenticated;
select t.ok((select customer_name from public.seller_queue(:'vid') where queue_position = 1) = '홍*동', '판매자 화면 이름 마스킹');
select t.ok((select customer_phone from public.seller_queue(:'vid') where queue_position = 1) = '010-****-0001', '대기 중 연락처 마스킹');
select t.ok((select count(*) from public.profiles) = 1, '판매자는 고객 프로필 직접 조회 불가');
select public.queue_set_status(:'q1', 'skip', '연락 안 됨');
select t.ok((select queue_position from public.seller_queue(:'vid') where queue_id = :'q2') = 1, '순번 넘김 후 다음 고객 1번');
select t.ok((select count(*) from public.inquiry_queue_history where queue_id = :'q1') = 2, '순번 변경 이력 기록');
select public.queue_set_status(:'q2', 'consulting');
select public.contract_create(:'q2', '{}') as cid \gset
select t.ok((select status from public.vehicles where id = :'vid') = 'reserved', '계약 생성 시 차량 예약');
select t.ok((select total_amount from public.contracts where id = :'cid') = 956900 * 48, '총액 계산');
select public.contract_document_register(:'cid', null, :'cid' || '/original/contract.pdf', 'abc123', 120000, 'sign', null, '자동차 장기렌트 계약서') as did \gset
select t.ok((select status from public.contracts where id = :'cid') = 'sent', '서명 서류 발송 시 계약 sent');
select t.fails(format('select public.doc_soft_delete(%L, %L, %L)', 'contract_documents', :'did', 'x'),
               'CONTRACT_ACTIVE', '진행 중 계약 서류 삭제 불가');
select t.fails(format('delete from public.contract_documents where id = %L', :'did'), 'permission denied', '서류 DELETE 권한 없음');
reset role;

-- 다른 고객(홍길동)은 남의 계약·서류를 못 봄
select set_config('request.jwt.claims', '{"sub":"40000000-0000-0000-0000-000000000001","role":"authenticated"}', false);
set role authenticated;
select t.ok((select count(*) from public.contracts) = 0, '남의 계약 안 보임');
select t.ok((select count(*) from public.contract_documents) = 0, '남의 계약 서류 안 보임');
select t.ok(not app.can_read_contract_file(:'cid' || '/original/contract.pdf'), '남의 계약 파일 다운로드 불가');
reset role;

-- 계약 고객(이영희): 내려받기 → 서명본 업로드
select set_config('request.jwt.claims', '{"sub":"40000000-0000-0000-0000-000000000002","role":"authenticated"}', false);
set role authenticated;
select t.ok((select count(*) from public.document_deliveries) = 1, '받은 서류 1건');
select t.ok(app.can_read_contract_file(:'cid' || '/original/contract.pdf'), '계약 고객은 원본 파일 읽기 가능');
select t.ok(app.can_upload_signed(:'cid' || '/signed/40000000-0000-0000-0000-000000000002/p1.jpg'), '서명본 업로드 경로 허용');
select t.ok(not app.can_upload_signed(:'cid' || '/original/hack.pdf'), '원본 폴더 업로드 차단');
select public.delivery_mark_downloaded(id) from public.document_deliveries;
select public.signed_upload_register(:'cid', :'did', array[:'cid' || '/signed/40000000-0000-0000-0000-000000000002/merged.pdf'],
                                     2, 'application/pdf', 400000, 'def456', 'Galaxy S24') as uid1 \gset
reset role;

-- 판매자: 반려 → 고객 재업로드 → 승인 → 인도 확인(verified)
select set_config('request.jwt.claims', '{"sub":"30000000-0000-0000-0000-000000000001","role":"authenticated"}', false);
set role authenticated;
select public.signed_upload_review(:'uid1', false, '서명란 누락');
select t.ok((select status from public.contracts where id = :'cid') = 'sent', '반려 시 계약 sent로 복귀');
reset role;
select set_config('request.jwt.claims', '{"sub":"40000000-0000-0000-0000-000000000002","role":"authenticated"}', false);
set role authenticated;
select public.signed_upload_register(:'cid', :'did', array[:'cid' || '/signed/40000000-0000-0000-0000-000000000002/merged2.pdf'],
                                     2, 'application/pdf', 400000, 'ghi789') as uid2 \gset
reset role;

-- 수수료 규칙: 전체 2% vs 우리 조직+대형 SUV 정액 30만원 → 구체적인 쪽(조직+소분류) 선택
insert into ops.commission_rules(name, calc_type, rate_bp) values ('기본 2%', 'percent', 200);
insert into ops.commission_rules(name, calc_type, flat_amount, org_id, category_id)
values ('서울 오토 대형 SUV', 'flat', 300000, '10000000-0000-0000-0000-000000000001', :'cat');

select set_config('request.jwt.claims', '{"sub":"30000000-0000-0000-0000-000000000001","role":"authenticated"}', false);
set role authenticated;
select t.fails(format('select public.contract_verify(%L)', :'cid'), 'SIGNED_UPLOAD_NOT_ACCEPTED', '서명본 승인 전 확정 불가');
select public.signed_upload_review(:'uid2', true);
select public.contract_verify(:'cid');
select t.ok((select status from public.contracts where id = :'cid') = 'verified', '계약 verified');
select t.ok((select status from public.vehicles where id = :'vid') = 'sold', '확정 시 차량 판매 완료');
select t.ok((select total_contracts from public.seller_public_stats where seller_id = auth.uid()) = 1, '공개 실적 1건');
reset role;
select t.ok((select commission_amount from ops.settlement_records where contract_id = :'cid') = 300000, '가장 구체적인 수수료 규칙 적용');
select t.ok((select status from public.inquiry_queue where id = :'q1') = 'closed', '판매 완료 시 남은 대기 자동 마감');

-- ---------- MASTER: SUPER 숨김, ops 차단 ----------
select set_config('request.jwt.claims', '{"sub":"20000000-0000-0000-0000-000000000001","role":"authenticated"}', false);
set role authenticated;
select t.fails('select * from ops.super_admins', 'permission denied', 'MASTER는 ops 스키마 접근 불가');
select t.fails('select * from ops.commission_rules', 'permission denied', 'MASTER는 수수료 규칙 접근 불가');
select t.fails('select * from ops.pick_commission_rule(gen_random_uuid())', 'permission denied', 'MASTER는 ops 함수 실행 불가');
select t.ok((select count(*) from public.profiles) = 2, 'MASTER는 자기 조직 소속(본인+판매자)만');
select t.ok((select count(*) from public.profiles where user_id = '00000000-0000-0000-0000-00000000005a') = 0, 'SUPER 계정 안 보임');
select t.ok((select count(*) from public.audit_logs) > 0, 'MASTER는 자기 조직 감사 로그 조회');
select t.ok((select count(*) from public.audit_logs where actor_id = '00000000-0000-0000-0000-00000000005a') = 0, '감사 로그에 SUPER id 없음');
select t.ok((select count(*) from public.audit_logs where target_table like 'ops.%') = 0, 'ops 변경 로그는 MASTER에게 안 보임');
select t.ok((select count(*) from public.contract_documents) = 0, 'MASTER는 계약 서류 내용 못 봄');
select t.fails($$select public.report_contracts('2026-01-01', '2026-12-31', 'count')$$, 'REPORT_NOT_ALLOWED', '공개 설정 꺼져 있으면 보고서 차단');
reset role;
update ops.report_visibility set can_view = true where role = 'master' and item = 'count';
select set_config('request.jwt.claims', '{"sub":"20000000-0000-0000-0000-000000000001","role":"authenticated"}', false);
set role authenticated;
select t.ok((public.report_contracts('2026-01-01', '2027-12-31', 'count')->'data'->>'contract_count')::int = 1, '공개 설정 켜면 건수 보고서');
select t.fails($$select public.report_contracts('2026-01-01', '2026-12-31', 'amount')$$, 'REPORT_NOT_ALLOWED', '금액 항목은 여전히 차단');
reset role;

-- 익명: 공개 카탈로그만
select set_config('request.jwt.claims', '{"role":"anon"}', false);
set role anon;
select t.fails('select * from public.profiles', 'permission denied', '익명은 프로필 접근 불가');
select t.fails('select * from public.contracts', 'permission denied', '익명은 계약 접근 불가');
select t.ok(public.ping() like 'pong%', 'ping');
reset role;

-- ---------- 계약 종료 → 소프트 삭제 → 보관 기간 ----------
update public.contracts set ends_at = current_date - 1 where id = :'cid';
select set_config('request.jwt.claims', '', false);
select ops.daily_rollover();
select t.ok((select status from public.contracts where id = :'cid') = 'ended', '기간 끝난 계약 ended');
select t.ok((select count(*) from ops.monthly_statistics where contract_count > 0) >= 1, '월별 통계 집계');

select set_config('request.jwt.claims', '{"sub":"30000000-0000-0000-0000-000000000001","role":"authenticated"}', false);
set role authenticated;
select public.doc_soft_delete('contract_documents', :'did', '계약 종료 정리');
select t.ok((select count(*) from public.contract_documents where id = :'did') = 0, '소프트 삭제 후 목록에서 사라짐');
select t.ok(not app.can_read_contract_file(:'cid' || '/original/contract.pdf'), '삭제된 서류는 다운로드 URL 불가');
select t.ok((select doc_count from public.doc_bulk_preview((select id from public.doc_types where name = '서명본'))) = 2, '구분값별 일괄 삭제 미리보기');
reset role;
select t.ok((select save_status || deleted_by_kind from public.contract_documents where id = :'did') = 'Nseller', 'DB 행은 남고 N·삭제자 기록');

select set_config('request.jwt.claims', '{"sub":"40000000-0000-0000-0000-000000000002","role":"authenticated"}', false);
set role authenticated;
select public.review_create(:'cid', 5, '친절했어요');
select t.fails(format('select public.review_create(%L, 4, %L)', :'cid', 'again'), 'duplicate', '리뷰는 계약당 1회');
reset role;

-- 보관 기간: 계약 종료 후 12개월 기본 → 지금은 대상 아님, 종료일을 과거로 돌리면 대상
select set_config('request.jwt.claims', '', false);
select t.ok((select count(*) from ops.retention_candidates(0) where contract_id = :'cid') = 0, '보관 기간 전에는 영구 삭제 대상 아님');
update public.contracts set ended_at = now() - interval '13 months' where id = :'cid';
select t.ok((select count(*) from ops.retention_candidates(0) where contract_id = :'cid') = 3, '보관 기간 지나면 계약 서류 3건 대상');
update public.contracts set retention_hold = true where id = :'cid';
select t.ok((select count(*) from ops.retention_candidates(0) where contract_id = :'cid') = 0, 'retention_hold면 자동 삭제 제외');
update public.contracts set retention_hold = false where id = :'cid';
select ops.mark_purged('contract_documents', :'did');
select t.ok((select file_path is null and sha256 = 'abc123' and purged_at is not null from public.contract_documents where id = :'did'), '영구 삭제: 경로 비우고 해시는 남김');
select t.fails('delete from public.audit_logs', 'append-only', '감사 로그 삭제 불가');

-- 기기 토큰: 본인 것만
select set_config('request.jwt.claims', '{"sub":"40000000-0000-0000-0000-000000000001","role":"authenticated"}', false);
set role authenticated;
select public.register_device_token('tok-1', 'android');
select t.ok((select count(*) from public.device_tokens) = 1, '기기 토큰 등록');
reset role;
select set_config('request.jwt.claims', '{"sub":"40000000-0000-0000-0000-000000000002","role":"authenticated"}', false);
set role authenticated;
select t.ok((select count(*) from public.device_tokens) = 0, '남의 기기 토큰 안 보임');
reset role;

-- 대시보드로 만드는 최고마스터 계정: 허용 목록에 있으면 휴대폰 없이 생성, 프로필 없음
reset role;
select set_config('request.jwt.claims', '', false);
select t.fails($$insert into auth.users(email) values ('owner@example.com')$$, 'PHONE_REQUIRED', '허용 목록 밖 이메일 계정은 휴대폰 필요');
insert into ops.super_signup_allow(email) values ('Owner@Example.com');
insert into auth.users(email) values ('owner@example.com');
select t.ok((select count(*) from public.profiles p join auth.users u on u.id = p.user_id where u.email = 'owner@example.com') = 0, '허용 목록 계정은 프로필 없이 생성');

\echo ALL TESTS PASSED
