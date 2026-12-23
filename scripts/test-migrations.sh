#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DB_NAME="erp_phase0_test"

if ! sudo -u postgres psql -c "SELECT 1" >/dev/null 2>&1; then
  if command -v pg_ctlcluster >/dev/null 2>&1; then
    for cluster in /usr/lib/postgresql/*; do
      version="$(basename "$cluster")"
      sudo pg_ctlcluster "$version" main start || true
    done
  fi
  sudo service postgresql start || true
fi

sudo -u postgres psql -v ON_ERROR_STOP=1 -c "DROP DATABASE IF EXISTS ${DB_NAME};"
sudo -u postgres psql -v ON_ERROR_STOP=1 -c "CREATE DATABASE ${DB_NAME};"
sudo -u postgres psql -v ON_ERROR_STOP=1 -d "${DB_NAME}" -f "${ROOT}/tests/sql/supabase_stub.sql"
sudo -u postgres psql -v ON_ERROR_STOP=1 -d "${DB_NAME}" -f "${ROOT}/supabase/migrations/202612230001_phase0_foundation.sql"
sudo -u postgres psql -v ON_ERROR_STOP=1 -d "${DB_NAME}" -f "${ROOT}/supabase/migrations/202612230002_phase0_security.sql"
sudo -u postgres psql -v ON_ERROR_STOP=1 -d "${DB_NAME}" -f "${ROOT}/tests/sql/rls_assertions.sql"
sudo -u postgres psql -v ON_ERROR_STOP=1 -d "${DB_NAME}" -f "${ROOT}/supabase/migrations/202612230004_phase1_accounting_schema.sql"
sudo -u postgres psql -v ON_ERROR_STOP=1 -d "${DB_NAME}" -f "${ROOT}/supabase/migrations/202612230005_phase1_accounting_guards.sql"
sudo -u postgres psql -v ON_ERROR_STOP=1 -d "${DB_NAME}" -f "${ROOT}/supabase/migrations/202612230006_phase1_accounting_functions.sql"
sudo -u postgres psql -v ON_ERROR_STOP=1 -d "${DB_NAME}" -f "${ROOT}/supabase/migrations/202612230007_phase1_accounting_security.sql"
sudo -u postgres psql -v ON_ERROR_STOP=1 -d "${DB_NAME}" -f "${ROOT}/tests/sql/phase1_assertions.sql"

sudo -u postgres psql -v ON_ERROR_STOP=1 -d "${DB_NAME}" -f "${ROOT}/tests/sql/phase1_concurrency.sql"
set +e
sudo -u postgres psql -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', false); SELECT public.post_journal('dddddddd-dddd-dddd-dddd-dddddddddddd');" >/tmp/phase1-post-a.log 2>&1 &
pid_a=$!
sudo -u postgres psql -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', false); SELECT public.post_journal('dddddddd-dddd-dddd-dddd-dddddddddddd');" >/tmp/phase1-post-b.log 2>&1 &
pid_b=$!
wait "$pid_a"
status_a=$?
wait "$pid_b"
status_b=$?
set -e

successes=0
if [[ "$status_a" -eq 0 ]]; then successes=$((successes + 1)); fi
if [[ "$status_b" -eq 0 ]]; then successes=$((successes + 1)); fi
if [[ "$successes" -ne 1 ]]; then
  echo "Concurrent posting expected exactly one success, got ${successes}"
  cat /tmp/phase1-post-a.log /tmp/phase1-post-b.log
  exit 1
fi

posted_count="$(sudo -u postgres psql -d "${DB_NAME}" -Atc "SELECT count(*) FROM public.journal_entries WHERE id = 'dddddddd-dddd-dddd-dddd-dddddddddddd' AND status = 'posted'")"
if [[ "$posted_count" != "1" ]]; then
  echo "Concurrent posting left the journal in an unexpected state"
  exit 1
fi

echo "Phase 0 and Phase 1 migration tests passed."
