-- Phase 3.1 AP reversal-date and statement presentation assertions.

GRANT authenticated TO postgres;
CREATE TEMP TABLE p31 AS
SELECT (SELECT id FROM public.companies WHERE legal_name = 'Phase Three A') AS company_a;
GRANT SELECT ON p31 TO authenticated;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false);

SELECT public.create_supplier((SELECT company_a FROM p31), 'S31', 'Hardening supplier');

SELECT public.create_supplier_bill(
  (SELECT company_a FROM p31),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'S31' AND company_id = (SELECT company_a FROM p31)),
  'H-BILL', '2026-12-01', '2026-12-01', '2026-12-31',
  jsonb_build_array(jsonb_build_object(
    'description', 'Hardening bill', 'quantity', '1', 'unit_price', '40',
    'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p31) AND code = '6000')
  ))
);
SELECT public.post_supplier_bill_result(id, 'h-bill') FROM public.supplier_bills WHERE supplier_invoice_number = 'H-BILL';

SELECT public.create_supplier_adjustment(
  (SELECT company_a FROM p31),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'S31' AND company_id = (SELECT company_a FROM p31)),
  'supplier_debit_note', '2026-12-02',
  jsonb_build_array(jsonb_build_object(
    'description', 'Linked debit', 'amount', '5',
    'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p31) AND code = '6000')
  )),
  (SELECT id FROM public.supplier_bills WHERE supplier_invoice_number = 'H-BILL')
);
SELECT public.post_supplier_adjustment_result(id, 'h-linked-debit')
FROM public.supplier_adjustments WHERE idempotency_key IS NULL AND status = 'draft'
  AND supplier_id = (SELECT id FROM public.suppliers WHERE supplier_code = 'S31');

DO $$
DECLARE
  v_bill uuid := (SELECT id FROM public.supplier_bills WHERE supplier_invoice_number = 'H-BILL');
  v_before date := CURRENT_DATE - 1;
  v_recon jsonb;
BEGIN
  IF (SELECT outstanding_amount FROM public.supplier_bills WHERE id = v_bill) <> 45 THEN
    RAISE EXCEPTION 'linked debit note did not increase the bill';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.supplier_statement(
      (SELECT company_a FROM p31),
      (SELECT id FROM public.suppliers WHERE supplier_code = 'S31' AND company_id = (SELECT company_a FROM p31)),
      '2026-12-01', '2026-12-31', '2026-12-31'
    ) s
    WHERE s.document_type LIKE 'supplier_debit_note%'
      AND s.description LIKE '%included in linked bill%'
      AND s.outstanding_amount = 0
  ) THEN
    RAISE EXCEPTION 'linked debit note statement row was not marked as included in the bill';
  END IF;
  IF (
    SELECT outstanding_amount FROM public.supplier_statement(
      (SELECT company_a FROM p31),
      (SELECT id FROM public.suppliers WHERE supplier_code = 'S31' AND company_id = (SELECT company_a FROM p31)),
      '2026-12-01', '2026-12-31', '2026-12-31'
    ) s WHERE s.document_type = 'bill' AND s.original_amount = 40
  ) <> 45 THEN
    RAISE EXCEPTION 'bill statement outstanding did not include the linked debit note';
  END IF;

  PERFORM public.reverse_supplier_adjustment_result(
    (SELECT id FROM public.supplier_adjustments WHERE idempotency_key = 'h-linked-debit'),
    'remove linked debit', 'h-linked-rev'
  );
  IF (SELECT outstanding_amount FROM public.supplier_bills WHERE id = v_bill) <> 40 THEN
    RAISE EXCEPTION 'linked debit reversal did not restore the bill';
  END IF;

  PERFORM public.reverse_supplier_bill_result(v_bill, 'hardening reversal', 'h-bill-rev');
  IF (SELECT reversed_on FROM public.supplier_bills WHERE id = v_bill) <> CURRENT_DATE THEN
    RAISE EXCEPTION 'bill reversal effective date was not stored';
  END IF;
  IF (SELECT journal_date FROM public.journal_entries WHERE id = (SELECT reversal_journal_id FROM public.supplier_bills WHERE id = v_bill)) <> CURRENT_DATE THEN
    RAISE EXCEPTION 'bill reversal journal did not use the reversal effective date';
  END IF;
  IF (SELECT status FROM public.journal_entries WHERE id = (SELECT journal_id FROM public.supplier_bills WHERE id = v_bill)) <> 'reversed' THEN
    RAISE EXCEPTION 'original bill journal was not preserved as reversed';
  END IF;
  IF v_before >= DATE '2026-12-01' AND NOT EXISTS (
    SELECT 1 FROM public.ap_aging_detail((SELECT company_a FROM p31), v_before)
    WHERE supplier_code = 'S31' AND original_amount = 40 AND outstanding_amount = 45
  ) THEN
    RAISE EXCEPTION 'bill reversed after the reporting date disappeared from the earlier as-of date';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.ap_aging_detail((SELECT company_a FROM p31), CURRENT_DATE)
    WHERE supplier_code = 'S31' AND original_amount = 40
  ) THEN
    RAISE EXCEPTION 'bill reversed on the reporting date remained open';
  END IF;
  v_recon := public.ap_reconciliation((SELECT company_a FROM p31), v_before);
  IF v_recon ->> 'reconciliation_status' <> 'reconciled' THEN
    RAISE EXCEPTION 'reconciliation failed before the reversal date: %', v_recon;
  END IF;
  v_recon := public.ap_reconciliation((SELECT company_a FROM p31), CURRENT_DATE);
  IF v_recon ->> 'reconciliation_status' <> 'reconciled' THEN
    RAISE EXCEPTION 'reconciliation failed on the reversal date: %', v_recon;
  END IF;
  IF public.reverse_supplier_bill_result(v_bill, 'hardening reversal', 'h-bill-rev') ->> 'outcome' <> 'replayed' THEN
    RAISE EXCEPTION 'bill reversal retry was not idempotent';
  END IF;
END;
$$;

SELECT public.create_supplier_bill(
  (SELECT company_a FROM p31),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'S31' AND company_id = (SELECT company_a FROM p31)),
  'H-PAY', '2026-12-03', '2026-12-03', '2027-01-02',
  jsonb_build_array(jsonb_build_object(
    'description', 'Paid bill', 'quantity', '1', 'unit_price', '30',
    'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p31) AND code = '6000')
  ))
);
SELECT public.post_supplier_bill_result(id, 'h-pay-bill') FROM public.supplier_bills WHERE supplier_invoice_number = 'H-PAY';
SELECT public.create_supplier_payment(
  (SELECT company_a FROM p31),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'S31' AND company_id = (SELECT company_a FROM p31)),
  '2026-12-04', 'bank_transfer', 10, 'MYR', 1
);
SELECT public.post_supplier_payment_result(id, 'h-pay-1')
FROM public.supplier_payments WHERE amount = 10 AND status = 'draft'
  AND supplier_id = (SELECT id FROM public.suppliers WHERE supplier_code = 'S31');
SELECT public.allocate_supplier_payment_result(
  (SELECT id FROM public.supplier_payments WHERE idempotency_key = 'h-pay-1'),
  (SELECT id FROM public.supplier_bills WHERE supplier_invoice_number = 'H-PAY'),
  10, 'h-alloc-1'
);
SELECT public.create_supplier_payment(
  (SELECT company_a FROM p31),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'S31' AND company_id = (SELECT company_a FROM p31)),
  '2026-12-05', 'bank_transfer', 20, 'MYR', 1
);
SELECT public.post_supplier_payment_result(id, 'h-pay-2')
FROM public.supplier_payments WHERE amount = 20 AND status = 'draft'
  AND supplier_id = (SELECT id FROM public.suppliers WHERE supplier_code = 'S31');
SELECT public.allocate_supplier_payment_result(
  (SELECT id FROM public.supplier_payments WHERE idempotency_key = 'h-pay-2'),
  (SELECT id FROM public.supplier_bills WHERE supplier_invoice_number = 'H-PAY'),
  20, 'h-alloc-2'
);

DO $$
DECLARE
  v_bill uuid := (SELECT id FROM public.supplier_bills WHERE supplier_invoice_number = 'H-PAY');
  v_payment uuid := (SELECT id FROM public.supplier_payments WHERE idempotency_key = 'h-pay-2');
BEGIN
  IF (SELECT outstanding_amount FROM public.supplier_bills WHERE id = v_bill) <> 0 THEN
    RAISE EXCEPTION 'multiple allocations did not settle the bill';
  END IF;
  PERFORM public.reverse_supplier_payment_result(v_payment, 'reverse second payment');
  IF (SELECT reversed_on FROM public.supplier_payments WHERE id = v_payment) <> CURRENT_DATE THEN
    RAISE EXCEPTION 'payment reversal effective date was not stored';
  END IF;
  IF (SELECT outstanding_amount FROM public.supplier_bills WHERE id = v_bill) <> 20 THEN
    RAISE EXCEPTION 'payment reversal did not restore the bill';
  END IF;
  IF CURRENT_DATE - 1 >= DATE '2026-12-05' AND EXISTS (
    SELECT 1 FROM public.ap_aging_detail((SELECT company_a FROM p31), CURRENT_DATE - 1)
    WHERE document_reference = (SELECT bill_number FROM public.supplier_bills WHERE id = v_bill)
  ) THEN
    RAISE EXCEPTION 'historical bill balance ignored allocations that were still posted before reversal';
  END IF;
  IF (SELECT unallocated_advances FROM public.ap_aging((SELECT company_a FROM p31), CURRENT_DATE) WHERE supplier_code = 'S31') <> 0 THEN
    RAISE EXCEPTION 'reversed payment remained an unallocated advance';
  END IF;
  IF (SELECT unallocated_advances FROM public.ap_aging((SELECT company_a FROM p31), CURRENT_DATE - 1) WHERE supplier_code = 'S31') <> 0
     AND CURRENT_DATE - 1 >= DATE '2026-12-05' THEN
    RAISE EXCEPTION 'payment reversed after the reporting date disappeared from the earlier advance balance';
  END IF;
END;
$$;

SELECT public.create_supplier_adjustment(
  (SELECT company_a FROM p31),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'S31' AND company_id = (SELECT company_a FROM p31)),
  'supplier_debit_note', '2026-12-06',
  jsonb_build_array(jsonb_build_object(
    'description', 'Standalone debit', 'amount', '7',
    'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p31) AND code = '6000')
  ))
);
SELECT public.post_supplier_adjustment_result(id, 'h-standalone-debit')
FROM public.supplier_adjustments
WHERE status = 'draft' AND supplier_id = (SELECT id FROM public.suppliers WHERE supplier_code = 'S31')
  AND adjustment_type = 'supplier_debit_note' AND bill_id IS NULL;

DO $$
DECLARE
  v_recon jsonb;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.ap_aging_detail((SELECT company_a FROM p31), CURRENT_DATE)
    WHERE supplier_code = 'S31' AND original_amount = 7 AND outstanding_myr = 7
  ) THEN
    RAISE EXCEPTION 'standalone debit note carrying amount was not reported';
  END IF;
  v_recon := public.ap_reconciliation((SELECT company_a FROM p31), CURRENT_DATE);
  IF v_recon ->> 'reconciliation_status' <> 'reconciled' THEN
    RAISE EXCEPTION 'hardening reconciliation failed: %', v_recon;
  END IF;
END;
$$;

SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000002', false);
DO $$
DECLARE
  v_error text;
BEGIN
  DECLARE
    v_result jsonb;
    v_bill uuid;
  BEGIN
    SELECT id INTO v_bill FROM public.supplier_bills WHERE supplier_invoice_number = 'H-PAY';
    IF v_bill IS NULL THEN
      v_result := jsonb_build_object('outcome', 'not_found');
    ELSE
      v_result := public.reverse_supplier_bill_result(v_bill, 'cross company', 'h-cross');
    END IF;
    IF v_result ->> 'outcome' NOT IN ('not_found', 'rejected') THEN
      RAISE EXCEPTION 'cross-company reversal should have failed: %', v_result;
    END IF;
  END;
END;
$$;

RESET ROLE;
