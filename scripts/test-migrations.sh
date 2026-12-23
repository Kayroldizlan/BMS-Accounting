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
run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612230012_phase2_1_ar_hardening.sql"
run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612230013_phase2_1_remediation.sql"
run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612230014_phase2_1_final_hardening.sql"
run_sql "${DB_NAME}" "${ROOT}/tests/sql/phase2_1_assertions.sql"
run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612230015_phase3_ap_schema.sql"
run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612230016_phase3_ap_functions.sql"
run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612230017_phase3_ap_security.sql"
run_sql "${DB_NAME}" "${ROOT}/tests/sql/phase3_assertions.sql"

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

fulfil_order="$(sudo -u postgres psql -d "${DB_NAME}" -Atc "SELECT id FROM public.sales_orders WHERE order_date = '2026-12-25' AND company_id = (SELECT id FROM public.companies WHERE legal_name = 'Phase Two A')")"
fulfil_line="$(sudo -u postgres psql -d "${DB_NAME}" -Atc "SELECT id FROM public.sales_order_lines WHERE order_id = '${fulfil_order}'")"
set +e
sudo -u postgres psql -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.fulfil_sales_order('${fulfil_order}', '2026-12-25', jsonb_build_array(jsonb_build_object('order_line_id', '${fulfil_line}', 'quantity', '3')), 'concurrent-fulfil-a');" >/tmp/phase21-fulfil-a.log 2>&1 &
pid_a=$!
sudo -u postgres psql -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.fulfil_sales_order('${fulfil_order}', '2026-12-25', jsonb_build_array(jsonb_build_object('order_line_id', '${fulfil_line}', 'quantity', '3')), 'concurrent-fulfil-b');" >/tmp/phase21-fulfil-b.log 2>&1 &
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
  echo "Concurrent fulfilment expected exactly one success, got ${successes}"
  cat /tmp/phase21-fulfil-a.log /tmp/phase21-fulfil-b.log
  exit 1
fi
fulfilled_qty="$(sudo -u postgres psql -d "${DB_NAME}" -Atc "SELECT fulfilled_quantity FROM public.sales_order_lines WHERE id = '${fulfil_line}'")"
if [[ "$fulfilled_qty" != "5.0000" ]]; then
  echo "Concurrent fulfilment left an unexpected quantity ${fulfilled_qty}"
  exit 1
fi

credit_customer="$(sudo -u postgres psql -d "${DB_NAME}" -Atc "SELECT id FROM public.customers WHERE customer_code = 'CPOS' AND company_id = (SELECT id FROM public.companies WHERE legal_name = 'Phase Two A')")"
sudo -u postgres psql -v ON_ERROR_STOP=1 -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.create_sales_invoice((SELECT id FROM public.companies WHERE legal_name = 'Phase Two A'), '${credit_customer}', '2026-12-27', '2027-01-26', 'MYR', 1, 'exclusive', 0, '[{\"description\":\"Race A\",\"quantity\":\"1\",\"unit_price\":\"30\"}]'::jsonb); SELECT public.create_sales_invoice((SELECT id FROM public.companies WHERE legal_name = 'Phase Two A'), '${credit_customer}', '2026-12-28', '2027-01-27', 'MYR', 1, 'exclusive', 0, '[{\"description\":\"Race B\",\"quantity\":\"1\",\"unit_price\":\"30\"}]'::jsonb);"
invoice_a="$(sudo -u postgres psql -d "${DB_NAME}" -Atc "SELECT id FROM public.sales_invoices WHERE customer_id = '${credit_customer}' AND invoice_date = '2026-12-27' AND status = 'draft'")"
invoice_b="$(sudo -u postgres psql -d "${DB_NAME}" -Atc "SELECT id FROM public.sales_invoices WHERE customer_id = '${credit_customer}' AND invoice_date = '2026-12-28' AND status = 'draft'")"
set +e
sudo -u postgres psql -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.post_sales_invoice('${invoice_a}');" >/tmp/phase21-credit-a.log 2>&1 &
pid_a=$!
sudo -u postgres psql -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.post_sales_invoice('${invoice_b}');" >/tmp/phase21-credit-b.log 2>&1 &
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
  echo "Concurrent credit-limit posting expected exactly one success, got ${successes}"
  cat /tmp/phase21-credit-a.log /tmp/phase21-credit-b.log
  exit 1
fi

idem_order="$(sudo -u postgres psql -d "${DB_NAME}" -Atc "SELECT id FROM public.sales_orders WHERE order_date = '2027-01-02' AND company_id = (SELECT id FROM public.companies WHERE legal_name = 'Phase Two A')")"
idem_line="$(sudo -u postgres psql -d "${DB_NAME}" -Atc "SELECT id FROM public.sales_order_lines WHERE order_id = '${idem_order}' AND description = 'Idempotent A'")"
idem_before="$(sudo -u postgres psql -d "${DB_NAME}" -Atc "SELECT fulfilled_quantity FROM public.sales_order_lines WHERE id = '${idem_line}'")"
set +e
sudo -u postgres psql -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.fulfil_sales_order('${idem_order}', '2027-01-10', jsonb_build_array(jsonb_build_object('order_line_id', '${idem_line}', 'quantity', '1')), 'concurrent-idem-same');" >/tmp/phase21-idem-same-a.log 2>&1 &
pid_a=$!
sudo -u postgres psql -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.fulfil_sales_order('${idem_order}', '2027-01-10', jsonb_build_array(jsonb_build_object('order_line_id', '${idem_line}', 'quantity', '1')), 'concurrent-idem-same');" >/tmp/phase21-idem-same-b.log 2>&1 &
pid_b=$!
wait "$pid_a"
status_a=$?
wait "$pid_b"
status_b=$?
set -e
if [[ "$status_a" -ne 0 || "$status_b" -ne 0 ]]; then
  echo "Concurrent identical fulfilment requests expected both calls to succeed"
  cat /tmp/phase21-idem-same-a.log /tmp/phase21-idem-same-b.log
  exit 1
fi
idem_count="$(sudo -u postgres psql -d "${DB_NAME}" -Atc "SELECT count(*) FROM public.sales_order_fulfilments WHERE idempotency_key = 'concurrent-idem-same'")"
idem_after="$(sudo -u postgres psql -d "${DB_NAME}" -Atc "SELECT fulfilled_quantity FROM public.sales_order_lines WHERE id = '${idem_line}'")"
if [[ "$idem_count" != "1" ]]; then
  echo "Concurrent identical fulfilment requests created ${idem_count} fulfilments"
  exit 1
fi
expected_after="$(sudo -u postgres psql -d "${DB_NAME}" -Atc "SELECT (${idem_before}::numeric + 1)::numeric(20,4)")"
if [[ "$idem_after" != "$expected_after" ]]; then
  echo "Concurrent identical fulfilment changed quantity from ${idem_before} to ${idem_after}"
  exit 1
fi

set +e
sudo -u postgres psql -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.fulfil_sales_order('${idem_order}', '2027-01-11', jsonb_build_array(jsonb_build_object('order_line_id', '${idem_line}', 'quantity', '1')), 'concurrent-idem-conflict');" >/tmp/phase21-idem-conflict-a.log 2>&1 &
pid_a=$!
sudo -u postgres psql -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.fulfil_sales_order('${idem_order}', '2027-01-11', jsonb_build_array(jsonb_build_object('order_line_id', '${idem_line}', 'quantity', '2')), 'concurrent-idem-conflict');" >/tmp/phase21-idem-conflict-b.log 2>&1 &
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
  echo "Concurrent conflicting fulfilment expected exactly one success, got ${successes}"
  cat /tmp/phase21-idem-conflict-a.log /tmp/phase21-idem-conflict-b.log
  exit 1
fi
if ! grep -q "fulfilment idempotency conflict" /tmp/phase21-idem-conflict-a.log /tmp/phase21-idem-conflict-b.log; then
  echo "Concurrent conflicting fulfilment did not return an idempotency conflict"
  cat /tmp/phase21-idem-conflict-a.log /tmp/phase21-idem-conflict-b.log
  exit 1
fi
conflict_count="$(sudo -u postgres psql -d "${DB_NAME}" -Atc "SELECT count(*) FROM public.sales_order_fulfilments WHERE idempotency_key = 'concurrent-idem-conflict'")"
if [[ "$conflict_count" != "1" ]]; then
  echo "Concurrent conflicting fulfilment created ${conflict_count} fulfilments"
  exit 1
fi

retry_order="$(sudo -u postgres psql -d "${DB_NAME}" -Atc "SELECT id FROM public.sales_orders WHERE order_date = '2027-01-12' AND company_id = (SELECT id FROM public.companies WHERE legal_name = 'Phase Two A')")"
retry_line="$(sudo -u postgres psql -d "${DB_NAME}" -Atc "SELECT id FROM public.sales_order_lines WHERE order_id = '${retry_order}'")"
retry_fulfilment="$(sudo -u postgres psql -d "${DB_NAME}" -Atc "SELECT id FROM public.sales_order_fulfilments WHERE idempotency_key = 'retry-active-1'")"
sudo -u postgres psql -v ON_ERROR_STOP=1 -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.reverse_sales_order_fulfilment('${retry_order}', (SELECT id FROM public.sales_order_fulfilments WHERE idempotency_key = 'retry-new-key-1'), 'prepare concurrent reversed retry');"
set +e
sudo -u postgres psql -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.fulfil_sales_order_result('${retry_order}', '2027-01-12', jsonb_build_array(jsonb_build_object('order_line_id', '${retry_line}', 'quantity', '2')), 'retry-active-1');" >/tmp/phase21-reversed-a.log 2>&1 &
pid_a=$!
sudo -u postgres psql -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.fulfil_sales_order_result('${retry_order}', '2027-01-12', jsonb_build_array(jsonb_build_object('order_line_id', '${retry_line}', 'quantity', '2')), 'retry-active-1');" >/tmp/phase21-reversed-b.log 2>&1 &
pid_b=$!
wait "$pid_a"
status_a=$?
wait "$pid_b"
status_b=$?
set -e
if [[ "$status_a" -ne 0 || "$status_b" -ne 0 ]]; then
  echo "Concurrent reversed fulfilment retries expected both calls to return a result"
  cat /tmp/phase21-reversed-a.log /tmp/phase21-reversed-b.log
  exit 1
fi
if ! grep -q '"outcome": "reversed"' /tmp/phase21-reversed-a.log || ! grep -q '"outcome": "reversed"' /tmp/phase21-reversed-b.log; then
  echo "Concurrent reversed fulfilment retries did not both report reversed"
  cat /tmp/phase21-reversed-a.log /tmp/phase21-reversed-b.log
  exit 1
fi
reversed_posted="$(sudo -u postgres psql -d "${DB_NAME}" -Atc "SELECT count(*) FROM public.sales_order_fulfilments WHERE order_id = '${retry_order}' AND status = 'posted'")"
reversed_status="$(sudo -u postgres psql -d "${DB_NAME}" -Atc "SELECT status FROM public.sales_order_fulfilments WHERE id = '${retry_fulfilment}'")"
reversed_qty="$(sudo -u postgres psql -d "${DB_NAME}" -Atc "SELECT fulfilled_quantity FROM public.sales_order_lines WHERE id = '${retry_line}'")"
if [[ "$reversed_posted" != "0" || "$reversed_status" != "reversed" || "$reversed_qty" != "0.0000" ]]; then
  echo "Concurrent reversed fulfilment retry changed fulfilment state"
  exit 1
fi

echo "Phase 0, Phase 1, Phase 2, and Phase 3 migration tests passed."
