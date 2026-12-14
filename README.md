# 장기렌트 플랫폼 (rentcar-app)

고객·판매자 Android 앱 1개와 마스터·최고마스터 웹 콘솔 2개를 Supabase **무료 플랜** 위에 만듭니다.
기획 원본은 "장기렌트 플랫폼 개발 설계서", 화면은 승인된 디자인 초안(라이트 테마, Pretendard)을 따릅니다.

| 폴더 | 내용 |
|---|---|
| `supabase/migrations` | 전체 스키마, RLS, RPC, Storage 정책, 예약 작업, 기본값 |
| `supabase/tests` | 로컬 Postgres용 Supabase 흉내 스키마와 흐름·RLS 테스트 |
| `app` | Flutter 코드 하나에서 세 가지 빌드: 고객·판매자 앱 / 마스터 웹 / 최고마스터 웹 |
| `.github/workflows` | CI, 3일마다 keep-alive ping, 주간 DB 백업 |

## 구조 요약

- **역할**: SUPER MASTER(1계정) · MASTER · SELLER · USER. `profiles.role` + `permissions` 키.
- **SUPER MASTER 숨김**: 계정은 `ops.super_admins`에만 있고 `profiles`에는 없습니다. `ops` 스키마는 API에 노출하지 않고,
  최고마스터 웹은 `admin-*` Edge Function(JWT `app_metadata.is_super` + aal2 확인 → service role)만 부릅니다.
  감사 로그에는 `actor_kind = 'system'`, `actor_id = null`로 남아 MASTER 화면에는 "시스템"으로만 보입니다.
- **서류 소프트 삭제**: `contract_documents`, `signed_uploads`, `seller_document_storage`, `document_deliveries`
  (+ `vehicle_images`)에 `save_status(Y/N)`, `deleted_by`, `deleted_by_kind`, `deleted_at`, `delete_reason`, `purged_at`.
  DELETE 권한은 모든 역할에서 막고 `doc_soft_delete()` RPC로만 지웁니다. 진행 중 계약 서류는 삭제 불가.
- **자동 영구 삭제**: `ops.document_retention`(구분값별, 일·월 단위). `ops.retention_candidates()`로 대상을 뽑고
  Edge Function이 Storage에서 지운 뒤 `ops.mark_purged()` (행·해시는 남김). `retention_hold`인 계약은 제외.
- **구분값**: `doc_types` 테이블. 공통은 최고마스터, 조직 전용은 MASTER가 화면에서 관리.
- **수수료**: `ops.commission_rules`, 계약 verified 순간 가장 구체적인 규칙으로 `ops.settlement_records` 생성(규칙 사본 보관).
- **가입**: SMS 비용이 없도록 휴대폰 번호를 `{숫자}@phone.carrent.local` 이메일로 바꿔 Supabase Auth에 넣습니다(이메일 확인 끔).
  초대코드가 있으면 가입 트리거가 역할·조직·팀을 배정합니다.
- **이미지 압축**: 앱에서 차량 사진 1600px WebP q75 + 400px 썸네일, 서명본 1600px JPEG 장당 500KB 이하.

## 처음 설정

1. [supabase.com](https://supabase.com)에서 새 프로젝트(무료, 지역 **Seoul**) 생성
2. Authentication > Sign In / Providers > Email: **Confirm email 끄기**
3. Database > Extensions: `pg_cron` 켜기
4. 로컬에서
   ```bash
   npx supabase login
   npx supabase link --project-ref <프로젝트 ref>
   npx supabase db push        # supabase/migrations 적용
   ```
5. 최고마스터 계정 만들기 (SQL Editor, 한 번만)
   - 먼저 SQL Editor에서 이메일을 허용 목록에 넣습니다 (앱 가입 규칙인 휴대폰 확인을 이 계정만 건너뜀)
   ```sql
   insert into ops.super_signup_allow(email) values ('<운영자 이메일>');
   ```
   - Authentication > Users > Add user로 이메일/비밀번호 계정을 만든 뒤 (Auto Confirm 켬)
   ```sql
   update auth.users set raw_app_meta_data = raw_app_meta_data || '{"is_super":true}' where email = '<운영자 이메일>';
   insert into ops.super_admins(user_id) select id from auth.users where email = '<운영자 이메일>';
   delete from ops.super_signup_allow;
   ```
   - 최고마스터 웹에서 처음 로그인 후 OTP(TOTP) 등록
6. GitHub 저장소 Secrets: `SUPABASE_URL`, `SUPABASE_KEY`(Publishable key), `SUPABASE_DB_URL`(백업용)

## Edge Functions (`supabase/functions`)

| 함수 | 호출 | 하는 일 |
|---|---|---|
| `send-documents` | 판매자 | 보관함 서류를 계약 서류로 복사, SHA-256 기록, 고객에게 전달 |
| `upload-signed` | 고객 | 서명본 사진·PDF(장당 500KB, 최대 5장)를 PDF 하나로 묶어 저장, 계약 signed_uploaded |
| `purge-documents` | 예약 작업 / 최고마스터 | 보관 기간 지난 파일 Storage에서 삭제, "지금 영구 삭제" |
| `report-export` | MASTER·SELLER | can_download 확인 후 CSV, 감사 로그 |
| `notify` | DB 웹훅 | notifications INSERT → FCM 푸시 |
| `admin` | 최고마스터 | 현황, 조직·계정·역할 전환, 카테고리, 구분값, 보관 기간, 공개 설정, 가입 정책, 수수료·정산, 감사 로그, 삭제 서류 복구 |

Edge Function 시크릿(Project Settings > Edge Functions > Secrets): `CRON_SECRET`(임의의 긴 문자열), `FCM_SERVICE_ACCOUNT`(푸시 쓸 때).
`SUPABASE_URL`, `SUPABASE_DB_URL`, 키 값들은 Supabase가 자동으로 넣어 줍니다.

## 자동 배포 (선택)

GitHub 저장소 Secrets에 `SUPABASE_ACCESS_TOKEN`, `SUPABASE_DB_PASSWORD`를 넣으면 main에 합칠 때마다
`deploy-supabase` 워크플로가 마이그레이션과 Edge Functions를 배포합니다. `CRON_SECRET`도 넣으면 매일 04:00 KST에 자동 영구 삭제가 돕니다.

## 실행

```bash
cd app
flutter run --dart-define=SUPABASE_URL=https://<ref>.supabase.co --dart-define=SUPABASE_KEY=<publishable key>
flutter build web -t lib/main_master.dart   # 마스터 웹
flutter build web -t lib/main_super.dart    # 최고마스터 웹
```

## 테스트

```bash
PGHOST=localhost PGUSER=postgres bash scripts/test_db.sh   # 마이그레이션 + 흐름·RLS 테스트 (73개 항목)
```
