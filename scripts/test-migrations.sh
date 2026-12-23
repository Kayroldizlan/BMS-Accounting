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

# Read SQL as the invoking user and stream it to psql. The postgres OS user
# cannot read the GitHub Actions workspace, so psql -f fails with permission denied.
run_sql() {
  local database="$1"
  local file="$2"
  sudo -u postgres psql -v ON_ERROR_STOP=1 -d "$database" < "$file"
}

sudo -u postgres psql -v ON_ERROR_STOP=1 -c "DROP DATABASE IF EXISTS ${DB_NAME};"
sudo -u postgres psql -v ON_ERROR_STOP=1 -c "CREATE DATABASE ${DB_NAME};"
run_sql "${DB_NAME}" "${ROOT}/tests/sql/supabase_stub.sql"
run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612230001_phase0_foundation.sql"
run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612230002_phase0_security.sql"
run_sql "${DB_NAME}" "${ROOT}/tests/sql/rls_assertions.sql"
run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612230004_phase1_accounting_schema.sql"
run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612230005_phase1_accounting_guards.sql"
run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612230006_phase1_accounting_functions.sql"
run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612230007_phase1_accounting_security.sql"
run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612230008_phase1_hardening.sql"
run_sql "${DB_NAME}" "${ROOT}/tests/sql/phase1_assertions.sql"
run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612230009_phase2_ar_schema.sql"
run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612230010_phase2_ar_functions.sql"
run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612230011_phase2_ar_security.sql"
run_sql "${DB_NAME}" "${ROOT}/tests/sql/phase2_assertions.sql"

run_sql "${DB_NAME}" "${ROOT}/tests/sql/phase1_concurrency.sql"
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

run_sql "${DB_NAME}" "${ROOT}/tests/sql/phase2_concurrency.sql"
invoice_id="$(sudo -u postgres psql -d "${DB_NAME}" -Atc "SELECT id FROM public.sales_invoices WHERE invoice_date = '2026-12-23' AND status = 'draft'")"
set +e
sudo -u postgres psql -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.post_sales_invoice('${invoice_id}');" >/tmp/phase2-post-a.log 2>&1 &
pid_a=$!
sudo -u postgres psql -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.post_sales_invoice('${invoice_id}');" >/tmp/phase2-post-b.log 2>&1 &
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
  echo "Concurrent invoice posting expected exactly one success, got ${successes}"
  cat /tmp/phase2-post-a.log /tmp/phase2-post-b.log
  exit 1
fi

receipt_id="$(sudo -u postgres psql -d "${DB_NAME}" -Atc "SELECT id FROM public.customer_receipts WHERE receipt_date = '2026-12-23' AND status = 'draft'")"
sudo -u postgres psql -v ON_ERROR_STOP=1 -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.post_customer_receipt('${receipt_id}');"
set +e
sudo -u postgres psql -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.allocate_customer_receipt('${receipt_id}', '${invoice_id}', 80);" >/tmp/phase2-alloc-a.log 2>&1 &
pid_a=$!
sudo -u postgres psql -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.allocate_customer_receipt('${receipt_id}', '${invoice_id}', 80);" >/tmp/phase2-alloc-b.log 2>&1 &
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
  echo "Concurrent receipt allocation expected exactly one success, got ${successes}"
  cat /tmp/phase2-alloc-a.log /tmp/phase2-alloc-b.log
  exit 1
fi

echo "Phase 0, Phase 1, and Phase 2 migration tests passed."
