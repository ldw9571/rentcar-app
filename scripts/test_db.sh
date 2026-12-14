#!/usr/bin/env bash
# 순수 Postgres 16에 Supabase 흉내 스키마 + 마이그레이션을 올리고 흐름·RLS 테스트를 돌립니다.
# 사용: PGHOST=localhost PGUSER=postgres bash scripts/test_db.sh
set -euo pipefail
cd "$(dirname "$0")/.."
DB=${TEST_DB:-carrent_test}
dropdb --if-exists "$DB"
createdb "$DB"
for f in supabase/tests/00_local_supabase_stub.sql supabase/migrations/*.sql; do
  echo "== $f"
  if ! out=$(psql -q -v ON_ERROR_STOP=1 -d "$DB" -f "$f" 2>&1); then
    echo "$out"; echo "FAILED: $f"; exit 1
  fi
done
psql -v ON_ERROR_STOP=1 -d "$DB" -f supabase/tests/10_flow_and_rls_test.sql 2>&1 | tee /tmp/test.out | grep -E "PASS|FAIL|ERROR|ALL TESTS"
grep -q "ALL TESTS PASSED" /tmp/test.out
