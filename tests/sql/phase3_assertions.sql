-- Phase 3 Accounts Payable assertions. Disposable database only.

INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
  ('a3000000-0000-0000-0000-000000000001', 'ap-owner@example.test', '{"full_name":"AP Owner"}'),
  ('a3000000-0000-0000-0000-000000000002', 'ap-other@example.test', '{"full_name":"AP Other"}'),
  ('a3000000-0000-0000-0000-000000000003', 'ap-viewer@example.test', '{"full_name":"AP Viewer"}'),
  ('a3000000-0000-0000-0000-000000000004', 'ap-accountant@example.test', '{"full_name":"AP Accountant"}');

GRANT authenticated TO postgres;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false);
SELECT public.create_company('Phase Three A', '202001003001', 'C30000000001', 'HQ');
SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000002', false);
SELECT public.create_company('Phase Three B', '202001003002', 'C30000000002', 'HQ');
RESET ROLE;

INSERT INTO public.memberships (company_id, user_id, role_code, status)
SELECT id, 'a3000000-0000-0000-0000-000000000003', 'viewer', 'active'
FROM public.companies WHERE legal_name = 'Phase Three A';
INSERT INTO public.memberships (company_id, user_id, role_code, status)
SELECT id, 'a3000000-0000-0000-0000-000000000004', 'accountant', 'active'
FROM public.companies WHERE legal_name = 'Phase Three A';

CREATE TEMP TABLE p3 AS
SELECT
  (SELECT id FROM public.companies WHERE legal_name = 'Phase Three A') AS company_a,
  (SELECT id FROM public.companies WHERE legal_name = 'Phase Three B') AS company_b;
GRANT SELECT ON p3 TO authenticated;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false);
SELECT public.create_fiscal_year((SELECT company_a FROM p3), 2026);

INSERT INTO public.chart_of_accounts (company_id, code, name, account_type_code, normal_balance, is_postable)
SELECT (SELECT company_a FROM p3), v.code, v.name, v.typ, v.nb, true
FROM (VALUES
  ('2100','Accounts payable','payable','credit'),
  ('1400','Supplier advances','current_asset','debit'),
  ('1410','Input tax','current_asset','debit'),
  ('1000','Bank','bank','debit'),
  ('3000','Opening equity','equity','credit'),
  ('6000','Purchases','operating_expense','debit'),
  ('4100','FX gain','other_income','credit'),
  ('5100','FX loss','other_expense','debit')
) AS v(code, name, typ, nb);

SELECT public.configure_ap_settings(
  (SELECT company_a FROM p3),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '2100'),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '1400'),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '1000'),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '3000'),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '1410'),
  NULL,
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '4100'),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '5100')
);

SELECT public.create_supplier((SELECT company_a FROM p3), 'S001', 'Supplier One', NULL, '202001009999', NULL, 'MYR', 30, NULL);
SELECT public.create_supplier((SELECT company_a FROM p3), 'SZERO', 'Zero credit', NULL, NULL, NULL, 'MYR', 0, 0);
SELECT public.create_supplier((SELECT company_a FROM p3), 'SFX', 'FX supplier', NULL, NULL, NULL, 'USD', 0, NULL);

DO $$
DECLARE
  v_error text;
BEGIN
  BEGIN
    PERFORM public.create_supplier((SELECT company_a FROM p3), 'S001', 'Duplicate');
    RAISE EXCEPTION 'duplicate supplier code should have failed';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'duplicate supplier code should have failed' THEN RAISE; END IF;
    IF v_error NOT LIKE '%supplier_code%' AND v_error NOT LIKE '%duplicate%' AND v_error NOT LIKE '%unique%' THEN
      RAISE EXCEPTION 'duplicate supplier failed for the wrong reason: %', v_error;
    END IF;
  END;
END;
$$;

SELECT public.update_supplier(
  (SELECT id FROM public.suppliers WHERE supplier_code = 'S001' AND company_id = (SELECT company_a FROM p3)),
  'Supplier One', NULL, NULL, 0, false
);
SELECT public.update_supplier(
  (SELECT id FROM public.suppliers WHERE supplier_code = 'S001' AND company_id = (SELECT company_a FROM p3)),
  'Supplier One', NULL, NULL, NULL, true
);

DO $$
DECLARE
  v_supplier uuid := (SELECT id FROM public.suppliers WHERE supplier_code = 'S001' AND company_id = (SELECT company_a FROM p3));
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.supplier_credit_limit_history
    WHERE supplier_id = v_supplier AND previous_limit IS NULL AND new_limit = 0
  ) THEN
    RAISE EXCEPTION 'NULL to zero credit limit was not audited';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.supplier_credit_limit_history
    WHERE supplier_id = v_supplier AND previous_limit = 0 AND new_limit IS NULL
  ) THEN
    RAISE EXCEPTION 'zero to NULL credit limit was not audited';
  END IF;
END;
$$;

SELECT public.set_supplier_status(
  (SELECT id FROM public.suppliers WHERE supplier_code = 'SZERO' AND company_id = (SELECT company_a FROM p3)),
  'inactive'
);

DO $$
DECLARE
  v_error text;
BEGIN
  BEGIN
    PERFORM public.create_supplier_bill(
      (SELECT company_a FROM p3),
      (SELECT id FROM public.suppliers WHERE supplier_code = 'SZERO' AND company_id = (SELECT company_a FROM p3)),
      'INV-INACTIVE', '2026-12-10', '2026-12-10', '2027-01-09',
      jsonb_build_array(jsonb_build_object(
        'description', 'Blocked', 'quantity', '1', 'unit_price', '10',
        'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '6000')
      ))
    );
    RAISE EXCEPTION 'inactive supplier bill should have failed';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'inactive supplier bill should have failed' THEN RAISE; END IF;
    IF v_error <> 'supplier is not active' THEN
      RAISE EXCEPTION 'inactive supplier failed for the wrong reason: %', v_error;
    END IF;
  END;
END;
$$;

SELECT public.set_supplier_status(
  (SELECT id FROM public.suppliers WHERE supplier_code = 'SZERO' AND company_id = (SELECT company_a FROM p3)),
  'active'
);

SELECT public.create_purchase_requisition(
  (SELECT company_a FROM p3), '2026-12-01',
  '[{"description":"Paper","quantity":"10","estimated_unit_price":"2"}]'::jsonb,
  'Admin', '2026-12-15', 'Office paper', 'ADM'
);
SELECT public.submit_purchase_requisition(id) FROM public.purchase_requisitions WHERE company_id = (SELECT company_a FROM p3);
SELECT public.approve_purchase_requisition(id, true, 'approved') FROM public.purchase_requisitions WHERE company_id = (SELECT company_a FROM p3);

SELECT public.create_purchase_order(
  (SELECT company_a FROM p3),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'S001' AND company_id = (SELECT company_a FROM p3)),
  '2026-12-02',
  '[{"description":"Paper","quantity":"10","unit_price":"2"}]'::jsonb
);
SELECT public.approve_purchase_order(id) FROM public.purchase_orders WHERE company_id = (SELECT company_a FROM p3);
SELECT public.send_purchase_order(id) FROM public.purchase_orders WHERE company_id = (SELECT company_a FROM p3);

SELECT public.create_goods_received_note(
  (SELECT id FROM public.purchase_orders WHERE company_id = (SELECT company_a FROM p3)),
  '2026-12-05',
  jsonb_build_array(jsonb_build_object(
    'purchase_order_line_id', (SELECT id FROM public.purchase_order_lines WHERE company_id = (SELECT company_a FROM p3)),
    'received_quantity', '4',
    'accepted_quantity', '4',
    'rejected_quantity', '0'
  ))
);
SELECT public.post_goods_received_note_result(id, 'grn-1') FROM public.goods_received_notes WHERE company_id = (SELECT company_a FROM p3);

DO $$
DECLARE
  v_journals integer;
  v_received numeric(20,4);
BEGIN
  SELECT received_quantity INTO v_received FROM public.purchase_order_lines WHERE company_id = (SELECT company_a FROM p3);
  IF v_received <> 4 THEN RAISE EXCEPTION 'partial receipt expected 4, got %', v_received; END IF;
  SELECT count(*) INTO v_journals FROM public.journal_entries WHERE company_id = (SELECT company_a FROM p3) AND description LIKE 'GRN-%';
  IF v_journals <> 0 THEN RAISE EXCEPTION 'GRN posting created a journal'; END IF;
END;
$$;

SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000004', false);
DO $$
DECLARE
  v_error text;
  v_grn uuid;
BEGIN
  v_grn := public.create_goods_received_note(
    (SELECT id FROM public.purchase_orders WHERE company_id = (SELECT company_a FROM p3)),
    '2026-12-06',
    jsonb_build_array(jsonb_build_object(
      'purchase_order_line_id', (SELECT id FROM public.purchase_order_lines WHERE company_id = (SELECT company_a FROM p3)),
      'received_quantity', '7',
      'accepted_quantity', '7',
      'rejected_quantity', '0'
    ))
  );
  BEGIN
    PERFORM public.post_goods_received_note_result(v_grn, 'grn-over');
    RAISE EXCEPTION 'over receipt should have failed';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'over receipt should have failed' THEN RAISE; END IF;
    IF v_error <> 'receipt exceeds the remaining purchase order quantity' THEN
      RAISE EXCEPTION 'over receipt failed for the wrong reason: %', v_error;
    END IF;
  END;
END;
$$;
SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false);

SELECT public.create_supplier_bill(
  (SELECT company_a FROM p3),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'S001' AND company_id = (SELECT company_a FROM p3)),
  'SUP-100', '2026-12-10', '2026-12-11', '2027-01-09',
  jsonb_build_array(jsonb_build_object(
    'description', 'Paper', 'quantity', '4', 'unit_price', '2',
    'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '6000'),
    'purchase_order_line_id', (SELECT id FROM public.purchase_order_lines WHERE company_id = (SELECT company_a FROM p3))
  )),
  'MYR', 1, 'exclusive',
  (SELECT id FROM public.purchase_orders WHERE company_id = (SELECT company_a FROM p3))
);

DO $$
DECLARE
  v_result jsonb;
  v_bill uuid;
  v_debit numeric(20,4);
  v_credit numeric(20,4);
BEGIN
  SELECT id INTO v_bill FROM public.supplier_bills WHERE supplier_invoice_number = 'SUP-100';
  v_result := public.post_supplier_bill_result(v_bill, 'bill-1');
  IF v_result ->> 'outcome' <> 'posted' THEN RAISE EXCEPTION 'bill posting failed: %', v_result; END IF;
  v_result := public.post_supplier_bill_result(v_bill, 'bill-1');
  IF v_result ->> 'outcome' <> 'replayed' THEN RAISE EXCEPTION 'bill replay failed: %', v_result; END IF;
  SELECT COALESCE(sum(jl.debit), 0), COALESCE(sum(jl.credit), 0) INTO v_debit, v_credit
  FROM public.journal_lines jl
  WHERE jl.journal_id = (SELECT journal_id FROM public.supplier_bills WHERE id = v_bill);
  IF v_debit <> 8 OR v_credit <> 8 THEN
    RAISE EXCEPTION 'supplier bill journal is not balanced: % %', v_debit, v_credit;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.journal_lines jl
    JOIN public.chart_of_accounts a ON a.id = jl.account_id
    WHERE jl.journal_id = (SELECT journal_id FROM public.supplier_bills WHERE id = v_bill)
      AND a.code = '2100' AND jl.credit = 8
  ) THEN
    RAISE EXCEPTION 'supplier bill did not credit accounts payable';
  END IF;
END;
$$;

SELECT public.create_supplier_bill(
  (SELECT company_a FROM p3),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'S001' AND company_id = (SELECT company_a FROM p3)),
  'SUP-100', '2026-12-12', '2026-12-12', '2027-01-11',
  jsonb_build_array(jsonb_build_object(
    'description', 'Duplicate', 'quantity', '1', 'unit_price', '2',
    'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '6000')
  ))
);

DO $$
DECLARE
  v_result jsonb;
BEGIN
  v_result := public.post_supplier_bill_result(
    (SELECT id FROM public.supplier_bills WHERE supplier_invoice_number = 'SUP-100' AND status = 'draft'),
    'bill-dup'
  );
  IF v_result ->> 'outcome' <> 'rejected' OR v_result ->> 'reason' <> 'possible duplicate supplier invoice' THEN
    RAISE EXCEPTION 'duplicate supplier invoice was not rejected: %', v_result;
  END IF;
END;
$$;

SELECT public.create_supplier_payment(
  (SELECT company_a FROM p3),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'S001' AND company_id = (SELECT company_a FROM p3)),
  '2026-12-15', 'bank_transfer', 8, 'MYR', 1
);
SELECT public.post_supplier_payment_result(id, 'pay-1')
FROM public.supplier_payments
WHERE supplier_id = (SELECT id FROM public.suppliers WHERE supplier_code = 'S001' AND company_id = (SELECT company_a FROM p3));

DO $$
DECLARE
  v_payment uuid;
BEGIN
  SELECT id INTO v_payment FROM public.supplier_payments
  WHERE supplier_id = (SELECT id FROM public.suppliers WHERE supplier_code = 'S001' AND company_id = (SELECT company_a FROM p3));
  IF NOT EXISTS (
    SELECT 1 FROM public.journal_lines jl
    JOIN public.chart_of_accounts a ON a.id = jl.account_id
    WHERE jl.journal_id = (SELECT journal_id FROM public.supplier_payments WHERE id = v_payment)
      AND a.code = '1400' AND jl.debit = 8
  ) THEN
    RAISE EXCEPTION 'supplier payment did not debit supplier advances';
  END IF;
  IF (SELECT outstanding_amount FROM public.supplier_bills WHERE supplier_invoice_number = 'SUP-100' AND status = 'posted') <> 8 THEN
    RAISE EXCEPTION 'unallocated payment reduced the bill';
  END IF;
END;
$$;

SELECT public.allocate_supplier_payment_result(
  (SELECT id FROM public.supplier_payments WHERE supplier_id = (SELECT id FROM public.suppliers WHERE supplier_code = 'S001' AND company_id = (SELECT company_a FROM p3))),
  (SELECT id FROM public.supplier_bills WHERE supplier_invoice_number = 'SUP-100' AND status = 'posted'),
  8,
  'alloc-1'
);

DO $$
BEGIN
  IF (SELECT outstanding_amount FROM public.supplier_bills WHERE supplier_invoice_number = 'SUP-100' AND bill_number IS NOT NULL) <> 0 THEN
    RAISE EXCEPTION 'allocation did not clear the bill';
  END IF;
  IF (SELECT unallocated_amount FROM public.supplier_payments WHERE payment_number IS NOT NULL AND supplier_id = (SELECT id FROM public.suppliers WHERE supplier_code = 'S001')) <> 0 THEN
    RAISE EXCEPTION 'allocation did not clear the advance';
  END IF;
END;
$$;

SELECT public.create_supplier_bill(
  (SELECT company_a FROM p3),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'SFX' AND company_id = (SELECT company_a FROM p3)),
  'FX-1', '2026-12-10', '2026-12-10', '2027-01-09',
  jsonb_build_array(jsonb_build_object(
    'description', 'FX bill', 'quantity', '1', 'unit_price', '1000',
    'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '6000')
  )),
  'USD', 4.5, 'exclusive', NULL
);
SELECT public.post_supplier_bill_result(id, 'fx-bill') FROM public.supplier_bills WHERE supplier_invoice_number = 'FX-1';
SELECT public.create_supplier_payment(
  (SELECT company_a FROM p3),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'SFX' AND company_id = (SELECT company_a FROM p3)),
  '2026-12-16', 'bank_transfer', 1000, 'USD', 4.6
);
SELECT public.post_supplier_payment_result(id, 'fx-pay')
FROM public.supplier_payments
WHERE supplier_id = (SELECT id FROM public.suppliers WHERE supplier_code = 'SFX' AND company_id = (SELECT company_a FROM p3));
SELECT public.allocate_supplier_payment_result(
  (SELECT id FROM public.supplier_payments WHERE supplier_id = (SELECT id FROM public.suppliers WHERE supplier_code = 'SFX' AND company_id = (SELECT company_a FROM p3))),
  (SELECT id FROM public.supplier_bills WHERE supplier_invoice_number = 'FX-1'),
  1000,
  'fx-alloc'
);

DO $$
DECLARE
  v_journal uuid;
BEGIN
  SELECT journal_id INTO v_journal FROM public.supplier_payment_allocations WHERE idempotency_key = 'fx-alloc';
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
    RAISE EXCEPTION 'realised FX loss allocation was not posted';
  END IF;
END;
$$;

SELECT public.create_supplier_adjustment(
  (SELECT company_a FROM p3),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'S001' AND company_id = (SELECT company_a FROM p3)),
  'supplier_debit_note', '2026-12-18',
  jsonb_build_array(jsonb_build_object(
    'description', 'Freight', 'amount', '5', 'tax_amount', '0',
    'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '6000')
  ))
);
SELECT public.post_supplier_adjustment_result(id, 'sdn-1')
FROM public.supplier_adjustments
WHERE adjustment_type = 'supplier_debit_note' AND company_id = (SELECT company_a FROM p3);

DO $$
DECLARE
  v_aging numeric(20,4);
  v_control numeric(20,4);
  v_advances numeric(20,4);
BEGIN
  SELECT COALESCE(sum(functional_outstanding), 0), COALESCE(sum(unallocated_advances), 0)
    INTO v_aging, v_advances
  FROM public.ap_aging((SELECT company_a FROM p3), '2026-12-31');
  v_control := public.ap_control_balance((SELECT company_a FROM p3), '2026-12-31');
  IF v_aging <> v_control THEN
    RAISE EXCEPTION 'AP aging % does not reconcile to control %', v_aging, v_control;
  END IF;
  IF v_advances <> 0 THEN
    RAISE EXCEPTION 'allocated advances were still reported as unallocated';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.supplier_statement(
      (SELECT company_a FROM p3),
      (SELECT id FROM public.suppliers WHERE supplier_code = 'S001' AND company_id = (SELECT company_a FROM p3)),
      '2026-12-01', '2026-12-31'
    )
  ) THEN
    RAISE EXCEPTION 'supplier statement returned no posted movements';
  END IF;
END;
$$;

SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000003', false);
DO $$
DECLARE
  v_error text;
BEGIN
  BEGIN
    PERFORM public.create_supplier((SELECT company_a FROM p3), 'SVIEW', 'Viewer supplier');
    RAISE EXCEPTION 'viewer supplier create should have failed';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'viewer supplier create should have failed' THEN RAISE; END IF;
    IF v_error <> 'permission denied: ap.supplier.create' THEN
      RAISE EXCEPTION 'viewer create failed for the wrong reason: %', v_error;
    END IF;
  END;
END;
$$;

SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000002', false);
DO $$
DECLARE
  v_count integer;
BEGIN
  SELECT count(*) INTO v_count FROM public.suppliers WHERE company_id = (SELECT company_a FROM p3);
  IF v_count <> 0 THEN RAISE EXCEPTION 'Phase Three B can read Phase Three A suppliers'; END IF;
END;
$$;

SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false);
SELECT public.import_supplier_opening_balances(
  (SELECT company_a FROM p3),
  (SELECT id FROM public.fiscal_years WHERE company_id = (SELECT company_a FROM p3)),
  '2026-04-01',
  'ap-opening',
  jsonb_build_array(jsonb_build_object(
    'supplier_id', (SELECT id FROM public.suppliers WHERE supplier_code = 'S001' AND company_id = (SELECT company_a FROM p3)),
    'document_reference', 'OP-1',
    'amount', '20',
    'currency', 'MYR',
    'exchange_rate', '1'
  ))
);

DO $$
DECLARE
  v_result jsonb;
BEGIN
  v_result := public.post_supplier_opening_balances_result(
    (SELECT id FROM public.supplier_opening_batches WHERE company_id = (SELECT company_a FROM p3))
  );
  IF v_result ->> 'outcome' <> 'posted' THEN
    RAISE EXCEPTION 'supplier opening balances were not posted: %', v_result;
  END IF;
  IF (SELECT status FROM public.supplier_opening_batches WHERE company_id = (SELECT company_a FROM p3)) <> 'posted' THEN
    RAISE EXCEPTION 'supplier opening batch was not marked posted';
  END IF;
END;
$$;

RESET ROLE;
