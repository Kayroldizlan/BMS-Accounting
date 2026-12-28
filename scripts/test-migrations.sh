#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DB_NAME="erp_phase0_test"

# TEST_DB_DOCKER=1 runs the suite in a throwaway, network-isolated container.
# This is the local option on machines without a postgres OS user.
if [[ "${TEST_DB_DOCKER:-}" == "1" ]]; then
  CONTAINER="erp-db-test-$$"
  docker run -d --rm --name "$CONTAINER" --network none \
    -e POSTGRES_HOST_AUTH_METHOD=trust "${TEST_DB_IMAGE:-postgres:17-alpine}" >/dev/null
  trap 'docker rm -f "$CONTAINER" >/dev/null 2>&1 || true' EXIT
  for _ in $(seq 1 60); do
    if docker exec "$CONTAINER" pg_isready -h 127.0.0.1 -U postgres >/dev/null 2>&1; then break; fi
    sleep 1
  done
  pg() { docker exec -i "$CONTAINER" psql -U postgres "$@"; }
else
  pg() { sudo -u postgres psql "$@"; }
  if ! pg -c "SELECT 1" >/dev/null 2>&1; then
    if command -v pg_ctlcluster >/dev/null 2>&1; then
      for cluster in /usr/lib/postgresql/*; do
        version="$(basename "$cluster")"
        sudo pg_ctlcluster "$version" main start || true
      done
    fi
    sudo service postgresql start || true
  fi
fi

# Read SQL as the invoking user and stream it to psql. The postgres OS user
# cannot read the GitHub Actions workspace, so psql -f fails with permission denied.
run_sql() {
  local database="$1"
  local file="$2"
  pg -v ON_ERROR_STOP=1 -d "$database" < "$file"
}

pg -v ON_ERROR_STOP=1 -c "DROP DATABASE IF EXISTS ${DB_NAME};"
pg -v ON_ERROR_STOP=1 -c "CREATE DATABASE ${DB_NAME};"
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
run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612230018_phase3_ap_remediation_schema.sql"
run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612230019_phase3_ap_remediation_functions.sql"
run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612230020_phase3_ap_remediation_security.sql"
run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612230021_phase3_ap_reporting.sql"
run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612230022_phase3_1_ap_hardening.sql"
run_sql "${DB_NAME}" "${ROOT}/tests/sql/phase3_assertions.sql"
run_sql "${DB_NAME}" "${ROOT}/tests/sql/phase3_remediation_assertions.sql"
run_sql "${DB_NAME}" "${ROOT}/tests/sql/phase3_reporting_assertions.sql"
run_sql "${DB_NAME}" "${ROOT}/tests/sql/phase3_1_assertions.sql"

pg -v ON_ERROR_STOP=1 -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false); SELECT public.create_supplier_bill((SELECT id FROM public.companies WHERE legal_name = 'Phase Three A'), (SELECT id FROM public.suppliers WHERE supplier_code = 'S31'), 'H-RACE', '2026-12-07', '2026-12-07', '2027-01-06', jsonb_build_array(jsonb_build_object('description', 'Race reverse', 'quantity', '1', 'unit_price', '9', 'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT id FROM public.companies WHERE legal_name = 'Phase Three A') AND code = '6000'))));"
race_bill="$(pg -d "${DB_NAME}" -Atc "SELECT id FROM public.supplier_bills WHERE supplier_invoice_number = 'H-RACE'")"
pg -v ON_ERROR_STOP=1 -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false); SELECT public.post_supplier_bill_result('${race_bill}', 'h-race-bill');"
set +e
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false); SELECT public.reverse_supplier_bill_result('${race_bill}', 'concurrent hardening reversal', 'h-race-rev');" >/tmp/phase31-rev-a.log 2>&1 &
pid_a=$!
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false); SELECT public.reverse_supplier_bill_result('${race_bill}', 'concurrent hardening reversal', 'h-race-rev');" >/tmp/phase31-rev-b.log 2>&1 &
pid_b=$!
wait "$pid_a"
status_a=$?
wait "$pid_b"
status_b=$?
set -e
if [[ "$status_a" -ne 0 || "$status_b" -ne 0 ]]; then
  echo "Concurrent Phase 3.1 bill reversal expected both calls to return a result"
  cat /tmp/phase31-rev-a.log /tmp/phase31-rev-b.log
  exit 1
fi
race_reversals="$(pg -d "${DB_NAME}" -Atc "SELECT count(*) FROM public.journal_entries WHERE reversal_of_id = (SELECT journal_id FROM public.supplier_bills WHERE id = '${race_bill}')")"
race_status="$(pg -d "${DB_NAME}" -Atc "SELECT status FROM public.supplier_bills WHERE id = '${race_bill}'")"
if [[ "$race_reversals" != "1" || "$race_status" != "reversed" ]]; then
  echo "Concurrent Phase 3.1 bill reversal left status ${race_status} and ${race_reversals} reversal journals"
  cat /tmp/phase31-rev-a.log /tmp/phase31-rev-b.log
  exit 1
fi

adj_id="$(pg -d "${DB_NAME}" -Atc "SELECT id FROM public.supplier_adjustments WHERE status = 'draft' AND company_id = (SELECT id FROM public.companies WHERE legal_name = 'Phase Three A') LIMIT 1")"
if [[ -z "$adj_id" ]]; then
  pg -v ON_ERROR_STOP=1 -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false); SELECT public.create_supplier_adjustment((SELECT id FROM public.companies WHERE legal_name = 'Phase Three A'), (SELECT id FROM public.suppliers WHERE supplier_code = 'S001' AND company_id = (SELECT id FROM public.companies WHERE legal_name = 'Phase Three A')), 'supplier_debit_note', '2026-12-22', jsonb_build_array(jsonb_build_object('description', 'Concurrent note', 'amount', '7', 'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT id FROM public.companies WHERE legal_name = 'Phase Three A') AND code = '6000'))));"
  adj_id="$(pg -d "${DB_NAME}" -Atc "SELECT id FROM public.supplier_adjustments WHERE status = 'draft' AND company_id = (SELECT id FROM public.companies WHERE legal_name = 'Phase Three A') ORDER BY adjustment_date DESC LIMIT 1")"
fi
set +e
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false); SELECT public.post_supplier_adjustment_result('${adj_id}', 'concurrent-adj');" >/tmp/phase3-adj-a.log 2>&1 &
pid_a=$!
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false); SELECT public.post_supplier_adjustment_result('${adj_id}', 'concurrent-adj');" >/tmp/phase3-adj-b.log 2>&1 &
pid_b=$!
wait "$pid_a"
status_a=$?
wait "$pid_b"
status_b=$?
set -e
if [[ "$status_a" -ne 0 || "$status_b" -ne 0 ]]; then
  echo "Concurrent adjustment posting expected both calls to return a result"
  cat /tmp/phase3-adj-a.log /tmp/phase3-adj-b.log
  exit 1
fi
adj_journals="$(pg -d "${DB_NAME}" -Atc "SELECT count(*) FROM public.journal_entries WHERE source_id = '${adj_id}' AND source_type = 'supplier_debit_note' AND status = 'posted'")"
if [[ "$adj_journals" != "1" ]]; then
  echo "Concurrent adjustment posting created ${adj_journals} journals"
  cat /tmp/phase3-adj-a.log /tmp/phase3-adj-b.log
  exit 1
fi

owner_line="$(pg -d "${DB_NAME}" -Atc "SELECT l.id FROM public.purchase_order_lines l JOIN public.purchase_orders p ON p.id = l.purchase_order_id WHERE l.description = 'Owner line'")"
owner_po="$(pg -d "${DB_NAME}" -Atc "SELECT purchase_order_id FROM public.purchase_order_lines WHERE id = '${owner_line}'")"
company_a="$(pg -d "${DB_NAME}" -Atc "SELECT id FROM public.companies WHERE legal_name = 'Phase Three A'")"
supplier_a="$(pg -d "${DB_NAME}" -Atc "SELECT id FROM public.suppliers WHERE supplier_code = 'S001' AND company_id = '${company_a}'")"
expense_a="$(pg -d "${DB_NAME}" -Atc "SELECT id FROM public.chart_of_accounts WHERE company_id = '${company_a}' AND code = '6000'")"
pg -v ON_ERROR_STOP=1 -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false); SELECT public.create_supplier_bill('${company_a}', '${supplier_a}', 'PO-RACE-A', '2026-12-21', '2026-12-21', '2027-01-20', jsonb_build_array(jsonb_build_object('description', 'Race A', 'quantity', '3', 'unit_price', '4', 'expense_account_id', '${expense_a}', 'purchase_order_line_id', '${owner_line}')), 'MYR', 1, 'exclusive', '${owner_po}'); SELECT public.create_supplier_bill('${company_a}', '${supplier_a}', 'PO-RACE-B', '2026-12-21', '2026-12-21', '2027-01-20', jsonb_build_array(jsonb_build_object('description', 'Race B', 'quantity', '3', 'unit_price', '4', 'expense_account_id', '${expense_a}', 'purchase_order_line_id', '${owner_line}')), 'MYR', 1, 'exclusive', '${owner_po}');"
bill_race_a="$(pg -d "${DB_NAME}" -Atc "SELECT id FROM public.supplier_bills WHERE supplier_invoice_number = 'PO-RACE-A'")"
bill_race_b="$(pg -d "${DB_NAME}" -Atc "SELECT id FROM public.supplier_bills WHERE supplier_invoice_number = 'PO-RACE-B'")"
set +e
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false); SELECT public.post_supplier_bill_result('${bill_race_a}', 'po-race-a');" >/tmp/phase3-inv-a.log 2>&1 &
pid_a=$!
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false); SELECT public.post_supplier_bill_result('${bill_race_b}', 'po-race-b');" >/tmp/phase3-inv-b.log 2>&1 &
pid_b=$!
wait "$pid_a"
status_a=$?
wait "$pid_b"
status_b=$?
set -e
posted_race="$(pg -d "${DB_NAME}" -Atc "SELECT count(*) FROM public.supplier_bills WHERE supplier_invoice_number IN ('PO-RACE-A', 'PO-RACE-B') AND status = 'posted'")"
invoiced_race="$(pg -d "${DB_NAME}" -Atc "SELECT invoiced_quantity FROM public.purchase_order_lines WHERE id = '${owner_line}'")"
if [[ "$posted_race" != "1" || "$invoiced_race" != "5.0000" ]]; then
  echo "Concurrent PO invoicing expected one posted bill and invoiced quantity 5, got ${posted_race} and ${invoiced_race}"
  cat /tmp/phase3-inv-a.log /tmp/phase3-inv-b.log
  exit 1
fi

req_id="$(pg -d "${DB_NAME}" -Atc "SELECT id FROM public.purchase_requisitions WHERE description = 'Concurrent conversion'")"
if [[ -z "$req_id" ]]; then
  pg -v ON_ERROR_STOP=1 -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false); SELECT public.create_purchase_requisition('${company_a}', '2026-12-22', '[{\"description\":\"Race convert\",\"quantity\":\"5\",\"estimated_unit_price\":\"2\"}]'::jsonb, NULL, NULL, 'Concurrent conversion');"
  req_id="$(pg -d "${DB_NAME}" -Atc "SELECT id FROM public.purchase_requisitions WHERE description = 'Concurrent conversion'")"
  pg -v ON_ERROR_STOP=1 -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false); SELECT public.submit_purchase_requisition('${req_id}'); SELECT public.approve_purchase_requisition('${req_id}', true, 'ok');"
fi
req_line="$(pg -d "${DB_NAME}" -Atc "SELECT id FROM public.purchase_requisition_lines WHERE requisition_id = '${req_id}'")"
set +e
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false); SELECT public.convert_purchase_requisition_result('${req_id}', '${supplier_a}', '2026-12-22', jsonb_build_array(jsonb_build_object('description', 'Race convert', 'quantity', '5', 'unit_price', '2', 'requisition_line_id', '${req_line}')), 'conv-race-a');" >/tmp/phase3-conv-a.log 2>&1 &
pid_a=$!
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false); SELECT public.convert_purchase_requisition_result('${req_id}', '${supplier_a}', '2026-12-22', jsonb_build_array(jsonb_build_object('description', 'Race convert', 'quantity', '5', 'unit_price', '2', 'requisition_line_id', '${req_line}')), 'conv-race-b');" >/tmp/phase3-conv-b.log 2>&1 &
pid_b=$!
wait "$pid_a"
status_a=$?
wait "$pid_b"
status_b=$?
set -e
converted_qty="$(pg -d "${DB_NAME}" -Atc "SELECT converted_quantity FROM public.purchase_requisition_lines WHERE id = '${req_line}'")"
conv_success=0
grep -q '"outcome": "created"' /tmp/phase3-conv-a.log && conv_success=$((conv_success + 1))
grep -q '"outcome": "created"' /tmp/phase3-conv-b.log && conv_success=$((conv_success + 1))
if [[ "$conv_success" -ne 1 || "$converted_qty" != "5.0000" ]]; then
  echo "Concurrent requisition conversion expected one success and quantity 5, got ${conv_success} and ${converted_qty}"
  cat /tmp/phase3-conv-a.log /tmp/phase3-conv-b.log
  exit 1
fi

pg -v ON_ERROR_STOP=1 -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false); SELECT public.create_supplier('${company_a}', 'SRACE', 'Race credit', NULL, NULL, NULL, 'MYR', 0, 50); SELECT public.create_supplier_bill('${company_a}', (SELECT id FROM public.suppliers WHERE supplier_code = 'SRACE'), 'RACE-A', '2026-12-22', '2026-12-22', '2027-01-21', jsonb_build_array(jsonb_build_object('description', 'Race A', 'quantity', '1', 'unit_price', '30', 'expense_account_id', '${expense_a}'))); SELECT public.create_supplier_bill('${company_a}', (SELECT id FROM public.suppliers WHERE supplier_code = 'SRACE'), 'RACE-B', '2026-12-22', '2026-12-22', '2027-01-21', jsonb_build_array(jsonb_build_object('description', 'Race B', 'quantity', '1', 'unit_price', '30', 'expense_account_id', '${expense_a}')));"
race_bill_a="$(pg -d "${DB_NAME}" -Atc "SELECT id FROM public.supplier_bills WHERE supplier_invoice_number = 'RACE-A'")"
race_bill_b="$(pg -d "${DB_NAME}" -Atc "SELECT id FROM public.supplier_bills WHERE supplier_invoice_number = 'RACE-B'")"
set +e
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false); SELECT public.post_supplier_bill_result('${race_bill_a}', 'race-a');" >/tmp/phase3-credit-a.log 2>&1 &
pid_a=$!
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false); SELECT public.post_supplier_bill_result('${race_bill_b}', 'race-b');" >/tmp/phase3-credit-b.log 2>&1 &
pid_b=$!
wait "$pid_a"
status_a=$?
wait "$pid_b"
status_b=$?
set -e
credit_posted="$(pg -d "${DB_NAME}" -Atc "SELECT count(*) FROM public.supplier_bills WHERE supplier_invoice_number IN ('RACE-A', 'RACE-B') AND status = 'posted'")"
if [[ "$credit_posted" != "1" ]]; then
  echo "Concurrent supplier credit posting expected exactly one success, got ${credit_posted}"
  cat /tmp/phase3-credit-a.log /tmp/phase3-credit-b.log
  exit 1
fi

rev_bill="$(pg -d "${DB_NAME}" -Atc "SELECT id FROM public.supplier_bills WHERE supplier_invoice_number = 'LIM-NULL'")"
set +e
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false); SELECT public.reverse_supplier_bill_result('${rev_bill}', 'concurrent reversal', 'rev-concurrent');" >/tmp/phase3-rev-a.log 2>&1 &
pid_a=$!
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false); SELECT public.reverse_supplier_bill_result('${rev_bill}', 'concurrent reversal', 'rev-concurrent');" >/tmp/phase3-rev-b.log 2>&1 &
pid_b=$!
wait "$pid_a"
status_a=$?
wait "$pid_b"
status_b=$?
set -e
if [[ "$status_a" -ne 0 || "$status_b" -ne 0 ]]; then
  echo "Concurrent bill reversal expected both calls to return a result"
  cat /tmp/phase3-rev-a.log /tmp/phase3-rev-b.log
  exit 1
fi
rev_status="$(pg -d "${DB_NAME}" -Atc "SELECT status FROM public.supplier_bills WHERE id = '${rev_bill}'")"
rev_journals="$(pg -d "${DB_NAME}" -Atc "SELECT count(*) FROM public.journal_entries WHERE reversal_of_id = (SELECT journal_id FROM public.supplier_bills WHERE id = '${rev_bill}')")"
if [[ "$rev_status" != "reversed" || "$rev_journals" != "1" ]]; then
  echo "Concurrent bill reversal left status ${rev_status} and ${rev_journals} reversal journals"
  cat /tmp/phase3-rev-a.log /tmp/phase3-rev-b.log
  exit 1
fi

run_sql "${DB_NAME}" "${ROOT}/tests/sql/phase1_concurrency.sql"
set +e
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', false); SELECT public.post_journal('dddddddd-dddd-dddd-dddd-dddddddddddd');" >/tmp/phase1-post-a.log 2>&1 &
pid_a=$!
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', false); SELECT public.post_journal('dddddddd-dddd-dddd-dddd-dddddddddddd');" >/tmp/phase1-post-b.log 2>&1 &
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

posted_count="$(pg -d "${DB_NAME}" -Atc "SELECT count(*) FROM public.journal_entries WHERE id = 'dddddddd-dddd-dddd-dddd-dddddddddddd' AND status = 'posted'")"
if [[ "$posted_count" != "1" ]]; then
  echo "Concurrent posting left the journal in an unexpected state"
  exit 1
fi

run_sql "${DB_NAME}" "${ROOT}/tests/sql/phase2_concurrency.sql"
invoice_id="$(pg -d "${DB_NAME}" -Atc "SELECT id FROM public.sales_invoices WHERE invoice_date = '2026-12-23' AND status = 'draft'")"
set +e
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.post_sales_invoice('${invoice_id}');" >/tmp/phase2-post-a.log 2>&1 &
pid_a=$!
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.post_sales_invoice('${invoice_id}');" >/tmp/phase2-post-b.log 2>&1 &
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

receipt_id="$(pg -d "${DB_NAME}" -Atc "SELECT id FROM public.customer_receipts WHERE receipt_date = '2026-12-23' AND status = 'draft'")"
pg -v ON_ERROR_STOP=1 -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.post_customer_receipt('${receipt_id}');"
set +e
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.allocate_customer_receipt('${receipt_id}', '${invoice_id}', 80);" >/tmp/phase2-alloc-a.log 2>&1 &
pid_a=$!
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.allocate_customer_receipt('${receipt_id}', '${invoice_id}', 80);" >/tmp/phase2-alloc-b.log 2>&1 &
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

fulfil_order="$(pg -d "${DB_NAME}" -Atc "SELECT id FROM public.sales_orders WHERE order_date = '2026-12-25' AND company_id = (SELECT id FROM public.companies WHERE legal_name = 'Phase Two A')")"
fulfil_line="$(pg -d "${DB_NAME}" -Atc "SELECT id FROM public.sales_order_lines WHERE order_id = '${fulfil_order}'")"
set +e
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.fulfil_sales_order('${fulfil_order}', '2026-12-25', jsonb_build_array(jsonb_build_object('order_line_id', '${fulfil_line}', 'quantity', '3')), 'concurrent-fulfil-a');" >/tmp/phase21-fulfil-a.log 2>&1 &
pid_a=$!
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.fulfil_sales_order('${fulfil_order}', '2026-12-25', jsonb_build_array(jsonb_build_object('order_line_id', '${fulfil_line}', 'quantity', '3')), 'concurrent-fulfil-b');" >/tmp/phase21-fulfil-b.log 2>&1 &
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
fulfilled_qty="$(pg -d "${DB_NAME}" -Atc "SELECT fulfilled_quantity FROM public.sales_order_lines WHERE id = '${fulfil_line}'")"
if [[ "$fulfilled_qty" != "5.0000" ]]; then
  echo "Concurrent fulfilment left an unexpected quantity ${fulfilled_qty}"
  exit 1
fi

credit_customer="$(pg -d "${DB_NAME}" -Atc "SELECT id FROM public.customers WHERE customer_code = 'CPOS' AND company_id = (SELECT id FROM public.companies WHERE legal_name = 'Phase Two A')")"
pg -v ON_ERROR_STOP=1 -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.create_sales_invoice((SELECT id FROM public.companies WHERE legal_name = 'Phase Two A'), '${credit_customer}', '2026-12-27', '2027-01-26', 'MYR', 1, 'exclusive', 0, '[{\"description\":\"Race A\",\"quantity\":\"1\",\"unit_price\":\"30\"}]'::jsonb); SELECT public.create_sales_invoice((SELECT id FROM public.companies WHERE legal_name = 'Phase Two A'), '${credit_customer}', '2026-12-28', '2027-01-27', 'MYR', 1, 'exclusive', 0, '[{\"description\":\"Race B\",\"quantity\":\"1\",\"unit_price\":\"30\"}]'::jsonb);"
invoice_a="$(pg -d "${DB_NAME}" -Atc "SELECT id FROM public.sales_invoices WHERE customer_id = '${credit_customer}' AND invoice_date = '2026-12-27' AND status = 'draft'")"
invoice_b="$(pg -d "${DB_NAME}" -Atc "SELECT id FROM public.sales_invoices WHERE customer_id = '${credit_customer}' AND invoice_date = '2026-12-28' AND status = 'draft'")"
set +e
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.post_sales_invoice('${invoice_a}');" >/tmp/phase21-credit-a.log 2>&1 &
pid_a=$!
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.post_sales_invoice('${invoice_b}');" >/tmp/phase21-credit-b.log 2>&1 &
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

idem_order="$(pg -d "${DB_NAME}" -Atc "SELECT id FROM public.sales_orders WHERE order_date = '2027-01-02' AND company_id = (SELECT id FROM public.companies WHERE legal_name = 'Phase Two A')")"
idem_line="$(pg -d "${DB_NAME}" -Atc "SELECT id FROM public.sales_order_lines WHERE order_id = '${idem_order}' AND description = 'Idempotent A'")"
idem_before="$(pg -d "${DB_NAME}" -Atc "SELECT fulfilled_quantity FROM public.sales_order_lines WHERE id = '${idem_line}'")"
set +e
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.fulfil_sales_order('${idem_order}', '2027-01-10', jsonb_build_array(jsonb_build_object('order_line_id', '${idem_line}', 'quantity', '1')), 'concurrent-idem-same');" >/tmp/phase21-idem-same-a.log 2>&1 &
pid_a=$!
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.fulfil_sales_order('${idem_order}', '2027-01-10', jsonb_build_array(jsonb_build_object('order_line_id', '${idem_line}', 'quantity', '1')), 'concurrent-idem-same');" >/tmp/phase21-idem-same-b.log 2>&1 &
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
idem_count="$(pg -d "${DB_NAME}" -Atc "SELECT count(*) FROM public.sales_order_fulfilments WHERE idempotency_key = 'concurrent-idem-same'")"
idem_after="$(pg -d "${DB_NAME}" -Atc "SELECT fulfilled_quantity FROM public.sales_order_lines WHERE id = '${idem_line}'")"
if [[ "$idem_count" != "1" ]]; then
  echo "Concurrent identical fulfilment requests created ${idem_count} fulfilments"
  exit 1
fi
expected_after="$(pg -d "${DB_NAME}" -Atc "SELECT (${idem_before}::numeric + 1)::numeric(20,4)")"
if [[ "$idem_after" != "$expected_after" ]]; then
  echo "Concurrent identical fulfilment changed quantity from ${idem_before} to ${idem_after}"
  exit 1
fi

set +e
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.fulfil_sales_order('${idem_order}', '2027-01-11', jsonb_build_array(jsonb_build_object('order_line_id', '${idem_line}', 'quantity', '1')), 'concurrent-idem-conflict');" >/tmp/phase21-idem-conflict-a.log 2>&1 &
pid_a=$!
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.fulfil_sales_order('${idem_order}', '2027-01-11', jsonb_build_array(jsonb_build_object('order_line_id', '${idem_line}', 'quantity', '2')), 'concurrent-idem-conflict');" >/tmp/phase21-idem-conflict-b.log 2>&1 &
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
conflict_count="$(pg -d "${DB_NAME}" -Atc "SELECT count(*) FROM public.sales_order_fulfilments WHERE idempotency_key = 'concurrent-idem-conflict'")"
if [[ "$conflict_count" != "1" ]]; then
  echo "Concurrent conflicting fulfilment created ${conflict_count} fulfilments"
  exit 1
fi

retry_order="$(pg -d "${DB_NAME}" -Atc "SELECT id FROM public.sales_orders WHERE order_date = '2027-01-12' AND company_id = (SELECT id FROM public.companies WHERE legal_name = 'Phase Two A')")"
retry_line="$(pg -d "${DB_NAME}" -Atc "SELECT id FROM public.sales_order_lines WHERE order_id = '${retry_order}'")"
retry_fulfilment="$(pg -d "${DB_NAME}" -Atc "SELECT id FROM public.sales_order_fulfilments WHERE idempotency_key = 'retry-active-1'")"
pg -v ON_ERROR_STOP=1 -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.reverse_sales_order_fulfilment('${retry_order}', (SELECT id FROM public.sales_order_fulfilments WHERE idempotency_key = 'retry-new-key-1'), 'prepare concurrent reversed retry');"
set +e
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.fulfil_sales_order_result('${retry_order}', '2027-01-12', jsonb_build_array(jsonb_build_object('order_line_id', '${retry_line}', 'quantity', '2')), 'retry-active-1');" >/tmp/phase21-reversed-a.log 2>&1 &
pid_a=$!
pg -d "${DB_NAME}" -c "SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false); SELECT public.fulfil_sales_order_result('${retry_order}', '2027-01-12', jsonb_build_array(jsonb_build_object('order_line_id', '${retry_line}', 'quantity', '2')), 'retry-active-1');" >/tmp/phase21-reversed-b.log 2>&1 &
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
reversed_posted="$(pg -d "${DB_NAME}" -Atc "SELECT count(*) FROM public.sales_order_fulfilments WHERE order_id = '${retry_order}' AND status = 'posted'")"
reversed_status="$(pg -d "${DB_NAME}" -Atc "SELECT status FROM public.sales_order_fulfilments WHERE id = '${retry_fulfilment}'")"
reversed_qty="$(pg -d "${DB_NAME}" -Atc "SELECT fulfilled_quantity FROM public.sales_order_lines WHERE id = '${retry_line}'")"
if [[ "$reversed_posted" != "0" || "$reversed_status" != "reversed" || "$reversed_qty" != "0.0000" ]]; then
  echo "Concurrent reversed fulfilment retry changed fulfilment state"
  exit 1
fi

run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612230023_operations_schema.sql"
run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612230024_operations_functions.sql"
run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612230025_operations_security.sql"
run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612230026_lock_public_schema_migrations.sql"
run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612280027_fix_statement_journal_filter.sql"
run_sql "${DB_NAME}" "${ROOT}/tests/sql/operations_statements_assertions.sql"
run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612280028_document_corrections.sql"
run_sql "${DB_NAME}" "${ROOT}/tests/sql/document_corrections_assertions.sql"

fix_expense="$(pg -d "${DB_NAME}" -Atc "SELECT id FROM public.expenses WHERE description = 'Locked' AND status = 'posted' AND company_id = (SELECT id FROM public.companies WHERE legal_name = 'Corrections A')")"
fix_sql="SET ROLE authenticated; SELECT set_config('request.jwt.claim.sub', 'd5000000-0000-0000-0000-000000000001', false); SELECT public.correct_document('expense', '${fix_expense}', 'reverse', '2026-07-10', 'concurrent reversal');"
set +e
pg -d "${DB_NAME}" -c "${fix_sql}" >/tmp/fix-rev-a.log 2>&1 &
pid_a=$!
pg -d "${DB_NAME}" -c "${fix_sql}" >/tmp/fix-rev-b.log 2>&1 &
pid_b=$!
wait "$pid_a"
status_a=$?
wait "$pid_b"
status_b=$?
set -e
successes=0
if [[ "$status_a" -eq 0 ]]; then successes=$((successes + 1)); fi
if [[ "$status_b" -eq 0 ]]; then successes=$((successes + 1)); fi
fix_journals="$(pg -d "${DB_NAME}" -Atc "SELECT count(*) FROM public.journal_entries WHERE reversal_of_id = (SELECT journal_id FROM public.expenses WHERE id = '${fix_expense}')")"
if [[ "$successes" -ne 1 || "$fix_journals" != "1" ]] || ! grep -q "already corrected" /tmp/fix-rev-a.log /tmp/fix-rev-b.log; then
  echo "Concurrent document reversal expected one success, got ${successes} and ${fix_journals} reversal journals"
  cat /tmp/fix-rev-a.log /tmp/fix-rev-b.log
  exit 1
fi

run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612280029_myinvois_profiles.sql"
run_sql "${DB_NAME}" "${ROOT}/tests/sql/myinvois_profiles_assertions.sql"
run_sql "${DB_NAME}" "${ROOT}/supabase/migrations/202612280030_myinvois_processing.sql"
run_sql "${DB_NAME}" "${ROOT}/tests/sql/myinvois_processing_assertions.sql"

echo "Phase 0, Phase 1, Phase 2, and Phase 3 migration tests passed."
echo "Phase 3.1 migration tests passed."
echo "Operations, statement, role, and closed-period tests passed."
echo "Document correction tests passed."
echo "MyInvois profile tests passed."
echo "MyInvois processing tests passed."
