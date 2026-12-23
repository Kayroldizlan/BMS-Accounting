-- Phase 3 multi-currency statement, aging carrying value, and reconciliation.

GRANT authenticated TO postgres;
CREATE TEMP TABLE p3r AS
SELECT
  (SELECT id FROM public.companies WHERE legal_name = 'Phase Three A') AS company_a,
  (SELECT id FROM public.companies WHERE legal_name = 'Phase Three B') AS company_b;
GRANT SELECT ON p3r TO authenticated;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false);

SELECT public.create_supplier((SELECT company_a FROM p3r), 'SFX2', 'FX reporting supplier', NULL, NULL, NULL, 'USD', 0, NULL);
SELECT public.create_supplier((SELECT company_a FROM p3r), 'SMULTI', 'Multi currency supplier', NULL, NULL, NULL, 'MYR', 0, NULL);

-- USD 1,000 x 4.50 bill, USD 1,000 x 4.60 advance, then allocation.
SELECT public.create_supplier_bill(
  (SELECT company_a FROM p3r),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'SFX2' AND company_id = (SELECT company_a FROM p3r)),
  'FXR-1', '2026-12-10', '2026-12-10', '2027-01-09',
  jsonb_build_array(jsonb_build_object(
    'description', 'FX reporting bill', 'quantity', '1', 'unit_price', '1000',
    'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3r) AND code = '6000')
  )),
  'USD', 4.5, 'exclusive', NULL
);
SELECT public.post_supplier_bill_result(id, 'fxr-bill')
FROM public.supplier_bills WHERE supplier_invoice_number = 'FXR-1';
SELECT public.create_supplier_payment(
  (SELECT company_a FROM p3r),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'SFX2' AND company_id = (SELECT company_a FROM p3r)),
  '2026-12-16', 'bank_transfer', 1000, 'USD', 4.6
);
SELECT public.post_supplier_payment_result(id, 'fxr-pay')
FROM public.supplier_payments
WHERE supplier_id = (SELECT id FROM public.suppliers WHERE supplier_code = 'SFX2' AND company_id = (SELECT company_a FROM p3r))
  AND status = 'draft';

DO $$
DECLARE
  v_bill uuid := (SELECT id FROM public.supplier_bills WHERE supplier_invoice_number = 'FXR-1');
  v_payment uuid := (SELECT id FROM public.supplier_payments WHERE idempotency_key = 'fxr-pay');
  v_recon jsonb;
  v_detail record;
BEGIN
  IF (SELECT outstanding_amount FROM public.supplier_bills WHERE id = v_bill) <> 1000 THEN
    RAISE EXCEPTION 'unallocated advance settled the FX bill';
  END IF;
  SELECT * INTO v_detail FROM public.ap_aging_detail((SELECT company_a FROM p3r), '2026-12-31')
  WHERE document_reference = (SELECT bill_number FROM public.supplier_bills WHERE id = v_bill);
  IF v_detail.outstanding_amount <> 1000 OR v_detail.outstanding_myr <> 4500 OR v_detail.exchange_rate <> 4.5 THEN
    RAISE EXCEPTION 'open FX bill carrying amount was % %', v_detail.outstanding_amount, v_detail.outstanding_myr;
  END IF;
  IF (SELECT unallocated_advances FROM public.ap_aging((SELECT company_a FROM p3r), '2026-12-31') WHERE supplier_code = 'SFX2') <> 4600 THEN
    RAISE EXCEPTION 'unallocated FX advance was not reported at its MYR carrying amount';
  END IF;
  v_recon := public.ap_reconciliation((SELECT company_a FROM p3r), '2026-12-31');
  IF v_recon ->> 'reconciliation_status' <> 'reconciled' THEN
    RAISE EXCEPTION 'AP reconciliation failed before FX allocation: %', v_recon;
  END IF;
END;
$$;

SELECT public.allocate_supplier_payment_result(
  (SELECT id FROM public.supplier_payments WHERE idempotency_key = 'fxr-pay'),
  (SELECT id FROM public.supplier_bills WHERE supplier_invoice_number = 'FXR-1'),
  1000,
  'fxr-alloc'
);

DO $$
DECLARE
  v_bill uuid := (SELECT id FROM public.supplier_bills WHERE supplier_invoice_number = 'FXR-1');
  v_journal uuid := (SELECT journal_id FROM public.supplier_payment_allocations WHERE idempotency_key = 'fxr-alloc');
  v_summary jsonb;
  v_recon jsonb;
  v_rows integer;
BEGIN
  IF (SELECT outstanding_amount FROM public.supplier_bills WHERE id = v_bill) <> 0 THEN
    RAISE EXCEPTION 'FX bill was not fully settled';
  END IF;
  IF (SELECT unallocated_amount FROM public.supplier_payments WHERE idempotency_key = 'fxr-pay') <> 0 THEN
    RAISE EXCEPTION 'FX advance was not fully allocated';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.journal_lines jl JOIN public.chart_of_accounts a ON a.id = jl.account_id
    WHERE jl.journal_id = v_journal AND a.code = '2100' AND jl.debit = 4500
  ) OR NOT EXISTS (
    SELECT 1 FROM public.journal_lines jl JOIN public.chart_of_accounts a ON a.id = jl.account_id
    WHERE jl.journal_id = v_journal AND a.code = '1400' AND jl.credit = 4600
  ) OR NOT EXISTS (
    SELECT 1 FROM public.journal_lines jl JOIN public.chart_of_accounts a ON a.id = jl.account_id
    WHERE jl.journal_id = v_journal AND a.code = '5100' AND jl.debit = 100
  ) THEN
    RAISE EXCEPTION 'FX allocation did not post the realised loss';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.ap_aging_detail((SELECT company_a FROM p3r), '2026-12-31')
    WHERE document_reference = (SELECT bill_number FROM public.supplier_bills WHERE id = v_bill)
  ) THEN
    RAISE EXCEPTION 'settled FX bill remained on AP aging';
  END IF;
  IF (SELECT unallocated_advances FROM public.ap_aging((SELECT company_a FROM p3r), '2026-12-31') WHERE supplier_code = 'SFX2') <> 0 THEN
    RAISE EXCEPTION 'allocated FX advance remained outstanding';
  END IF;

  SELECT count(*) INTO v_rows
  FROM public.supplier_statement(
    (SELECT company_a FROM p3r),
    (SELECT id FROM public.suppliers WHERE supplier_code = 'SFX2' AND company_id = (SELECT company_a FROM p3r)),
    '2026-12-01', '2026-12-31', '2026-12-31'
  ) s
  WHERE s.currency = 'USD' AND s.exchange_rate IN (4.5, 4.6);
  IF v_rows < 2 THEN
    RAISE EXCEPTION 'FX statement did not preserve document currency and original rates';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.supplier_statement(
      (SELECT company_a FROM p3r),
      (SELECT id FROM public.suppliers WHERE supplier_code = 'SFX2' AND company_id = (SELECT company_a FROM p3r)),
      '2026-12-01', '2026-12-31', '2026-12-31'
    ) s
    WHERE s.document_type = 'bill' AND s.recognition_myr = 4500 AND s.outstanding_myr = 0
  ) THEN
    RAISE EXCEPTION 'FX statement did not report the bill carrying amount';
  END IF;
  v_summary := public.supplier_statement_summary(
    (SELECT company_a FROM p3r),
    (SELECT id FROM public.suppliers WHERE supplier_code = 'SFX2' AND company_id = (SELECT company_a FROM p3r)),
    '2026-12-01', '2026-12-31', '2026-12-31'
  );
  IF v_summary -> 'functional_summary' ->> 'currency' <> 'MYR' THEN
    RAISE EXCEPTION 'statement functional summary was not MYR';
  END IF;
  IF jsonb_array_length(v_summary -> 'balances_by_currency') <> 1
     OR v_summary -> 'balances_by_currency' -> 0 ->> 'currency' <> 'USD' THEN
    RAISE EXCEPTION 'statement mixed document currencies: %', v_summary;
  END IF;
  v_recon := public.ap_reconciliation((SELECT company_a FROM p3r), '2026-12-31');
  IF v_recon ->> 'reconciliation_status' <> 'reconciled' OR (v_recon ->> 'reconciliation_difference')::numeric <> 0 THEN
    RAISE EXCEPTION 'FX reconciliation failed: %', v_recon;
  END IF;
END;
$$;

-- FX gain: bill at 4.60, advance at 4.50.
SELECT public.create_supplier_bill(
  (SELECT company_a FROM p3r),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'SFX2' AND company_id = (SELECT company_a FROM p3r)),
  'FXR-GAIN', '2026-12-18', '2026-12-18', '2027-01-17',
  jsonb_build_array(jsonb_build_object(
    'description', 'FX gain bill', 'quantity', '1', 'unit_price', '100',
    'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3r) AND code = '6000')
  )),
  'USD', 4.6, 'exclusive', NULL
);
SELECT public.post_supplier_bill_result(id, 'fxr-gain-bill') FROM public.supplier_bills WHERE supplier_invoice_number = 'FXR-GAIN';
SELECT public.create_supplier_payment(
  (SELECT company_a FROM p3r),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'SFX2' AND company_id = (SELECT company_a FROM p3r)),
  '2026-12-19', 'bank_transfer', 100, 'USD', 4.5
);
SELECT public.post_supplier_payment_result(id, 'fxr-gain-pay')
FROM public.supplier_payments
WHERE supplier_id = (SELECT id FROM public.suppliers WHERE supplier_code = 'SFX2' AND company_id = (SELECT company_a FROM p3r))
  AND amount = 100 AND status = 'draft';
SELECT public.allocate_supplier_payment_result(
  (SELECT id FROM public.supplier_payments WHERE idempotency_key = 'fxr-gain-pay'),
  (SELECT id FROM public.supplier_bills WHERE supplier_invoice_number = 'FXR-GAIN'),
  100,
  'fxr-gain-alloc'
);

DO $$
DECLARE
  v_journal uuid := (SELECT journal_id FROM public.supplier_payment_allocations WHERE idempotency_key = 'fxr-gain-alloc');
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.journal_lines jl JOIN public.chart_of_accounts a ON a.id = jl.account_id
    WHERE jl.journal_id = v_journal AND a.code = '4100' AND jl.credit = 10
  ) THEN
    RAISE EXCEPTION 'realised FX gain was not posted';
  END IF;
END;
$$;

-- Partial payments and carrying value that is not outstanding times the original rate after rounding.
SELECT public.create_supplier_bill(
  (SELECT company_a FROM p3r),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'SMULTI' AND company_id = (SELECT company_a FROM p3r)),
  'PART-1', '2026-11-01', '2026-11-01', '2026-11-15',
  jsonb_build_array(jsonb_build_object(
    'description', 'Partial bill', 'quantity', '1', 'unit_price', '10',
    'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3r) AND code = '6000')
  )),
  'USD', 4.33333333, 'exclusive', NULL
);
SELECT public.post_supplier_bill_result(id, 'part-bill') FROM public.supplier_bills WHERE supplier_invoice_number = 'PART-1';
SELECT public.create_supplier_payment(
  (SELECT company_a FROM p3r),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'SMULTI' AND company_id = (SELECT company_a FROM p3r)),
  '2026-11-20', 'bank_transfer', 3.3333, 'USD', 4.33333333
);
SELECT public.post_supplier_payment_result(id, 'part-pay-1')
FROM public.supplier_payments WHERE idempotency_key IS NULL AND amount = 3.3333 AND status = 'draft';
SELECT public.allocate_supplier_payment_result(
  (SELECT id FROM public.supplier_payments WHERE amount = 3.3333 AND supplier_id = (SELECT id FROM public.suppliers WHERE supplier_code = 'SMULTI')),
  (SELECT id FROM public.supplier_bills WHERE supplier_invoice_number = 'PART-1'),
  3.3333,
  'part-alloc-1'
);
SELECT public.create_supplier_payment(
  (SELECT company_a FROM p3r),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'SMULTI' AND company_id = (SELECT company_a FROM p3r)),
  '2026-11-25', 'bank_transfer', 2, 'USD', 4.33333333
);
SELECT public.post_supplier_payment_result(id, 'part-pay-2')
FROM public.supplier_payments WHERE amount = 2 AND status = 'draft'
  AND supplier_id = (SELECT id FROM public.suppliers WHERE supplier_code = 'SMULTI');
SELECT public.allocate_supplier_payment_result(
  (SELECT id FROM public.supplier_payments WHERE idempotency_key = 'part-pay-2'),
  (SELECT id FROM public.supplier_bills WHERE supplier_invoice_number = 'PART-1'),
  2,
  'part-alloc-2'
);

DO $$
DECLARE
  v_bill public.supplier_bills%ROWTYPE;
  v_detail record;
  v_cleared numeric(20,4);
  v_recognised numeric(20,4);
  v_naive numeric(20,4);
BEGIN
  SELECT * INTO v_bill FROM public.supplier_bills WHERE supplier_invoice_number = 'PART-1';
  SELECT COALESCE(sum(jl.credit), 0) INTO v_recognised
  FROM public.journal_lines jl
  JOIN public.chart_of_accounts c ON c.id = jl.account_id
  WHERE jl.journal_id = v_bill.journal_id AND c.code = '2100';
  SELECT COALESCE(sum(jl.debit), 0) INTO v_cleared
  FROM public.supplier_payment_allocations a
  JOIN public.journal_lines jl ON jl.journal_id = a.journal_id
  JOIN public.chart_of_accounts c ON c.id = jl.account_id
  WHERE a.bill_id = v_bill.id AND c.code = '2100';
  SELECT * INTO v_detail FROM public.ap_aging_detail((SELECT company_a FROM p3r), '2026-12-31')
  WHERE document_reference = v_bill.bill_number;
  IF v_detail.outstanding_amount <> v_bill.outstanding_amount THEN
    RAISE EXCEPTION 'partial bill outstanding document amount was wrong';
  END IF;
  IF v_detail.outstanding_myr <> v_recognised - v_cleared THEN
    RAISE EXCEPTION 'partial bill MYR carrying amount was not taken from allocation journals';
  END IF;
  v_naive := round(v_bill.outstanding_amount * v_bill.exchange_rate, 4);
  IF v_detail.outstanding_myr = v_naive AND v_recognised - v_cleared <> v_naive THEN
    RAISE EXCEPTION 'partial carrying amount collapsed to outstanding times the original rate';
  END IF;
  IF v_detail.days_overdue < 31 OR v_detail.aging_bucket <> '31_60' THEN
    RAISE EXCEPTION 'partial bill aging bucket was %', v_detail.aging_bucket;
  END IF;
  IF (SELECT outstanding_myr FROM public.ap_aging_detail((SELECT company_a FROM p3r), '2026-11-10') WHERE document_reference = v_bill.bill_number)
     <> v_recognised THEN
    RAISE EXCEPTION 'historical aging did not keep the original carrying amount before settlement';
  END IF;
END;
$$;

-- Multiple currencies on one supplier statement stay separated.
SELECT public.create_supplier_bill(
  (SELECT company_a FROM p3r),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'SMULTI' AND company_id = (SELECT company_a FROM p3r)),
  'MYR-1', '2026-12-05', '2026-12-05', '2027-01-04',
  jsonb_build_array(jsonb_build_object(
    'description', 'MYR bill', 'quantity', '1', 'unit_price', '25',
    'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3r) AND code = '6000')
  )),
  'MYR', 1, 'exclusive', NULL
);
SELECT public.post_supplier_bill_result(id, 'myr-bill') FROM public.supplier_bills WHERE supplier_invoice_number = 'MYR-1';

DO $$
DECLARE
  v_summary jsonb;
  v_usd numeric(20,4);
  v_myr numeric(20,4);
BEGIN
  v_summary := public.supplier_statement_summary(
    (SELECT company_a FROM p3r),
    (SELECT id FROM public.suppliers WHERE supplier_code = 'SMULTI' AND company_id = (SELECT company_a FROM p3r)),
    '2026-11-01', '2026-12-31', '2026-12-31'
  );
  SELECT (item ->> 'closing_balance')::numeric INTO v_usd
  FROM jsonb_array_elements(v_summary -> 'balances_by_currency') item
  WHERE item ->> 'currency' = 'USD';
  SELECT (item ->> 'closing_balance')::numeric INTO v_myr
  FROM jsonb_array_elements(v_summary -> 'balances_by_currency') item
  WHERE item ->> 'currency' = 'MYR';
  IF v_usd IS NULL OR v_myr IS NULL OR v_usd = v_myr + v_usd THEN
    RAISE EXCEPTION 'multi-currency statement balances were combined: %', v_summary;
  END IF;
  IF v_myr <> 25 THEN
    RAISE EXCEPTION 'MYR statement closing balance was %', v_myr;
  END IF;
END;
$$;

-- Credit notes, debit notes, reversal, and company isolation.
SELECT public.create_supplier_adjustment(
  (SELECT company_a FROM p3r),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'SMULTI' AND company_id = (SELECT company_a FROM p3r)),
  'supplier_credit_note', '2026-12-06',
  jsonb_build_array(jsonb_build_object(
    'description', 'Open credit', 'amount', '4',
    'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3r) AND code = '6000')
  ))
);
SELECT public.post_supplier_adjustment_result(id, 'multi-credit')
FROM public.supplier_adjustments
WHERE company_id = (SELECT company_a FROM p3r) AND adjustment_type = 'supplier_credit_note' AND total = 4 AND status = 'draft';
SELECT public.create_supplier_adjustment(
  (SELECT company_a FROM p3r),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'SMULTI' AND company_id = (SELECT company_a FROM p3r)),
  'supplier_debit_note', '2026-12-06',
  jsonb_build_array(jsonb_build_object(
    'description', 'Open debit', 'amount', '6',
    'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3r) AND code = '6000')
  ))
);
SELECT public.post_supplier_adjustment_result(id, 'multi-debit')
FROM public.supplier_adjustments
WHERE company_id = (SELECT company_a FROM p3r) AND adjustment_type = 'supplier_debit_note' AND total = 6 AND status = 'draft'
  AND supplier_id = (SELECT id FROM public.suppliers WHERE supplier_code = 'SMULTI');

DO $$
DECLARE
  v_recon jsonb;
  v_credit uuid;
BEGIN
  IF (SELECT unallocated_credits FROM public.ap_aging((SELECT company_a FROM p3r), '2026-12-31') WHERE supplier_code = 'SMULTI') <> 4 THEN
    RAISE EXCEPTION 'unallocated credit was not reported separately';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.ap_aging_detail((SELECT company_a FROM p3r), '2026-12-31') d
    WHERE d.supplier_code = 'SMULTI' AND d.original_amount = 6 AND d.outstanding_myr = 6
  ) THEN
    RAISE EXCEPTION 'unlinked debit note was missing from aging detail';
  END IF;
  v_recon := public.ap_reconciliation((SELECT company_a FROM p3r), '2026-12-31');
  IF v_recon ->> 'reconciliation_status' <> 'reconciled' THEN
    RAISE EXCEPTION 'credit and debit reconciliation failed: %', v_recon;
  END IF;

  SELECT id INTO v_credit FROM public.supplier_adjustments WHERE idempotency_key = 'multi-credit';
  PERFORM public.reverse_supplier_adjustment_result(v_credit, 'reporting reversal', 'multi-credit-rev');
  IF (SELECT unallocated_credits FROM public.ap_aging((SELECT company_a FROM p3r), '2026-12-31') WHERE supplier_code = 'SMULTI') <> 0 THEN
    RAISE EXCEPTION 'reversed credit remained in aging';
  END IF;
  v_recon := public.ap_reconciliation((SELECT company_a FROM p3r), '2026-12-31');
  IF v_recon ->> 'reconciliation_status' <> 'reconciled' THEN
    RAISE EXCEPTION 'reconciliation failed after credit reversal: %', v_recon;
  END IF;
END;
$$;

SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000002', false);
DO $$
DECLARE
  v_error text;
BEGIN
  BEGIN
    PERFORM public.ap_reconciliation((SELECT company_a FROM p3r), '2026-12-31');
    RAISE EXCEPTION 'cross-company reconciliation should have failed';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'cross-company reconciliation should have failed' THEN RAISE; END IF;
    IF v_error <> 'permission denied: ap.report.read' THEN
      RAISE EXCEPTION 'cross-company reconciliation failed for the wrong reason: %', v_error;
    END IF;
  END;
  BEGIN
    PERFORM public.supplier_statement(
      (SELECT company_a FROM p3r),
      (SELECT id FROM public.suppliers WHERE supplier_code = 'SFX2' AND company_id = (SELECT company_a FROM p3r)),
      '2026-12-01', '2026-12-31'
    );
    RAISE EXCEPTION 'cross-company statement should have failed';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'cross-company statement should have failed' THEN RAISE; END IF;
    IF v_error <> 'permission denied: ap.report.read' THEN
      RAISE EXCEPTION 'cross-company statement failed for the wrong reason: %', v_error;
    END IF;
  END;
END;
$$;

RESET ROLE;
