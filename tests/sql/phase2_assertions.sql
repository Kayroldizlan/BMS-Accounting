-- Phase 2 AR assertions. Users exist only in the disposable test database.

INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
  ('a2000000-0000-0000-0000-000000000001', 'ar-owner@example.test', '{"full_name":"AR Owner"}'),
  ('a2000000-0000-0000-0000-000000000002', 'ar-book@example.test', '{"full_name":"AR Book"}'),
  ('a2000000-0000-0000-0000-000000000003', 'ar-other@example.test', '{"full_name":"AR Other"}');

GRANT authenticated TO postgres;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false);
SELECT public.create_company('Phase Two A', '202001002001', 'C20000000001', 'HQ');
SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000003', false);
SELECT public.create_company('Phase Two B', '202001002002', 'C20000000002', 'HQ');
RESET ROLE;

INSERT INTO public.memberships (company_id, user_id, role_code, status)
SELECT id, 'a2000000-0000-0000-0000-000000000002', 'bookkeeper', 'active'
FROM public.companies WHERE legal_name = 'Phase Two A';

CREATE TEMP TABLE p2 AS
SELECT
  (SELECT id FROM public.companies WHERE legal_name = 'Phase Two A') AS company_a,
  (SELECT id FROM public.companies WHERE legal_name = 'Phase Two B') AS company_b;
GRANT SELECT ON p2 TO authenticated;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false);
SELECT public.create_fiscal_year((SELECT company_a FROM p2), 2026);

INSERT INTO public.chart_of_accounts (company_id, code, name, account_type_code, normal_balance, is_postable)
SELECT (SELECT company_a FROM p2), v.code, v.name, v.typ, v.nb, true
FROM (VALUES
  ('1100','Trade receivables','receivable','debit'),
  ('1000','Bank','bank','debit'),
  ('1010','Cash','bank','debit'),
  ('2100','Output SST','current_liability','credit'),
  ('2200','Customer advances','current_liability','credit'),
  ('3000','Opening equity','equity','credit'),
  ('4000','Sales revenue','operating_revenue','credit'),
  ('4100','FX gain','other_income','credit'),
  ('5100','FX loss','other_expense','debit')
) AS v(code, name, typ, nb);

SELECT public.configure_ar_settings(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p2) AND code = '1100'),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p2) AND code = '4000'),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p2) AND code = '1000'),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p2) AND code = '2200'),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p2) AND code = '3000'),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p2) AND code = '2100'),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p2) AND code = '1010'),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p2) AND code = '4100'),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p2) AND code = '5100')
);

INSERT INTO public.tax_codes (company_id, code, name, rate)
VALUES ((SELECT company_a FROM p2), 'SST6', 'Service tax 6%', 0.060000);
INSERT INTO public.payment_terms (company_id, code, name, days)
VALUES ((SELECT company_a FROM p2), 'NET30', 'Net 30', 30);

SELECT public.create_customer(
  (SELECT company_a FROM p2), 'C001', 'Acme Sdn Bhd', 'business', 'local', 'C11111111111', 'MYR',
  '202001001111', 'W10-1808-32000123', 'acme@example.test', '+60312345678',
  (SELECT id FROM public.payment_terms WHERE company_id = (SELECT company_a FROM p2) AND code = 'NET30'),
  (SELECT id FROM public.tax_codes WHERE company_id = (SELECT company_a FROM p2) AND code = 'SST6'),
  0
);

DO $$
BEGIN
  BEGIN
    PERFORM public.create_customer(
      (SELECT company_a FROM p2), 'C001', 'Duplicate', 'business'
    );
    RAISE EXCEPTION 'duplicate customer code should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'duplicate customer code should have failed' THEN RAISE; END IF;
  END;
END;
$$;

SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000003', false);
DO $$
DECLARE
  v_count integer;
BEGIN
  SELECT count(*) INTO v_count FROM public.customers WHERE company_id = (SELECT company_a FROM p2);
  IF v_count <> 0 THEN
    RAISE EXCEPTION 'company B could read company A customers';
  END IF;
  BEGIN
    PERFORM public.create_sales_invoice(
      (SELECT company_a FROM p2),
      (SELECT id FROM public.customers WHERE customer_code = 'C001'),
      '2026-12-10', '2026-12-20', 'MYR', 1, 'exclusive', 0,
      '[{"description":"x","quantity":"1","unit_price":"10"}]'::jsonb
    );
    RAISE EXCEPTION 'cross-company invoice should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'cross-company invoice should have failed' THEN RAISE; END IF;
  END;
END;
$$;

SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false);

SELECT public.create_sales_quotation(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'C001'),
  '2026-12-01', '2027-03-31', 'exclusive', 0,
  jsonb_build_array(jsonb_build_object(
    'description', 'Consulting', 'quantity', '2', 'unit_price', '500', 'discount_amount', '0',
    'tax_code_id', (SELECT id FROM public.tax_codes WHERE company_id = (SELECT company_a FROM p2) AND code = 'SST6')
  ))
);

DO $$
DECLARE
  v_total numeric(20,4);
  v_tax numeric(20,4);
BEGIN
  SELECT total, tax_total INTO v_total, v_tax
  FROM public.sales_quotations
  WHERE company_id = (SELECT company_a FROM p2)
  ORDER BY created_at DESC LIMIT 1;
  IF v_total <> 1060.0000 OR v_tax <> 60.0000 THEN
    RAISE EXCEPTION 'exclusive quotation tax expected 1060/60, got %/%', v_total, v_tax;
  END IF;
END;
$$;

SELECT public.create_sales_quotation(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'C001'),
  '2026-12-01', '2026-12-02', 'inclusive', 0,
  jsonb_build_array(jsonb_build_object(
    'description', 'Inclusive', 'quantity', '1', 'unit_price', '106', 'discount_amount', '0',
    'tax_code_id', (SELECT id FROM public.tax_codes WHERE company_id = (SELECT company_a FROM p2) AND code = 'SST6')
  ))
);

DO $$
DECLARE
  v_id uuid;
  v_net numeric(20,4);
  v_tax numeric(20,4);
BEGIN
  SELECT id INTO v_id FROM public.sales_quotations
  WHERE company_id = (SELECT company_a FROM p2) AND price_mode = 'inclusive';
  SELECT line_net, tax_amount INTO v_net, v_tax FROM public.sales_quotation_lines WHERE quotation_id = v_id;
  IF v_net <> 100.0000 OR v_tax <> 6.0000 THEN
    RAISE EXCEPTION 'inclusive quotation expected net 100 tax 6, got % %', v_net, v_tax;
  END IF;
  BEGIN
    PERFORM public.accept_quotation(v_id);
    RAISE EXCEPTION 'expired quotation should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'expired quotation should have failed' THEN RAISE; END IF;
  END;
END;
$$;

SELECT public.accept_quotation(id)
FROM public.sales_quotations
WHERE company_id = (SELECT company_a FROM p2) AND price_mode = 'exclusive';

SELECT public.convert_quotation_to_order(id)
FROM public.sales_quotations
WHERE company_id = (SELECT company_a FROM p2) AND status = 'accepted';

DO $$
BEGIN
  BEGIN
    PERFORM public.convert_quotation_to_order(id)
    FROM public.sales_quotations
    WHERE company_id = (SELECT company_a FROM p2) AND status = 'accepted';
    RAISE EXCEPTION 'duplicate quotation conversion should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'duplicate quotation conversion should have failed' THEN RAISE; END IF;
  END;
END;
$$;

SELECT public.create_invoice_from_order(
  (SELECT id FROM public.sales_orders WHERE company_id = (SELECT company_a FROM p2) LIMIT 1),
  '2026-12-10',
  jsonb_build_array(jsonb_build_object(
    'order_line_id', (SELECT id FROM public.sales_order_lines WHERE company_id = (SELECT company_a FROM p2) LIMIT 1),
    'quantity', '1'
  ))
);

DO $$
DECLARE
  v_invoiced numeric(20,4);
BEGIN
  SELECT invoiced_quantity INTO v_invoiced FROM public.sales_order_lines WHERE company_id = (SELECT company_a FROM p2);
  IF v_invoiced <> 1.0000 THEN
    RAISE EXCEPTION 'partial invoicing expected quantity 1, got %', v_invoiced;
  END IF;
  BEGIN
    PERFORM public.create_invoice_from_order(
      (SELECT id FROM public.sales_orders WHERE company_id = (SELECT company_a FROM p2) LIMIT 1),
      '2026-12-11',
      jsonb_build_array(jsonb_build_object(
        'order_line_id', (SELECT id FROM public.sales_order_lines WHERE company_id = (SELECT company_a FROM p2) LIMIT 1),
        'quantity', '2'
      ))
    );
    RAISE EXCEPTION 'invoice beyond order quantity should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'invoice beyond order quantity should have failed' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM public.cancel_sales_order((SELECT id FROM public.sales_orders WHERE company_id = (SELECT company_a FROM p2) LIMIT 1));
    RAISE EXCEPTION 'cancelling an invoiced order should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'cancelling an invoiced order should have failed' THEN RAISE; END IF;
  END;
END;
$$;

SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000002', false);
DO $$
BEGIN
  BEGIN
    PERFORM public.post_sales_invoice(
      (SELECT id FROM public.sales_invoices WHERE company_id = (SELECT company_a FROM p2) AND status = 'draft' LIMIT 1)
    );
    RAISE EXCEPTION 'bookkeeper invoice post should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'bookkeeper invoice post should have failed' THEN RAISE; END IF;
  END;
END;
$$;

SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false);
SELECT public.post_sales_invoice(id)
FROM public.sales_invoices
WHERE company_id = (SELECT company_a FROM p2) AND status = 'draft';

DO $$
DECLARE
  v_debit numeric(20,4);
  v_credit numeric(20,4);
  v_status text;
  v_journals integer;
BEGIN
  SELECT status INTO v_status FROM public.sales_invoices WHERE company_id = (SELECT company_a FROM p2) AND invoice_number = 'INV-000001';
  IF v_status <> 'posted' THEN RAISE EXCEPTION 'invoice was not posted'; END IF;

  SELECT COALESCE(sum(jl.debit), 0), COALESCE(sum(jl.credit), 0)
    INTO v_debit, v_credit
  FROM public.sales_invoices i
  JOIN public.journal_lines jl ON jl.journal_id = i.journal_id
  WHERE i.invoice_number = 'INV-000001';
  IF v_debit <> v_credit OR v_debit <> 530.0000 THEN
    RAISE EXCEPTION 'invoice journal is not balanced at 530, got % %', v_debit, v_credit;
  END IF;

  SELECT count(*) INTO v_journals
  FROM public.journal_entries
  WHERE company_id = (SELECT company_a FROM p2) AND source_type = 'sales_invoice' AND status = 'posted';
  IF v_journals <> 1 THEN RAISE EXCEPTION 'expected one posted invoice journal'; END IF;

  BEGIN
    PERFORM public.post_sales_invoice(id) FROM public.sales_invoices WHERE invoice_number = 'INV-000001';
    RAISE EXCEPTION 'duplicate invoice posting should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'duplicate invoice posting should have failed' THEN RAISE; END IF;
  END;
END;
$$;

DO $$
DECLARE
  v_total numeric(20,4);
BEGIN
  BEGIN
    UPDATE public.sales_invoices SET total = 1 WHERE invoice_number = 'INV-000001';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;
  SELECT total INTO v_total FROM public.sales_invoices WHERE invoice_number = 'INV-000001';
  IF v_total <> 530.0000 THEN RAISE EXCEPTION 'posted invoice was modified'; END IF;
END;
$$;

RESET ROLE;
DO $$
BEGIN
  BEGIN
    UPDATE public.sales_invoices SET total = 1 WHERE invoice_number = 'INV-000001';
    RAISE EXCEPTION 'posted invoice trigger should have rejected the update';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'posted invoice trigger should have rejected the update' THEN RAISE; END IF;
  END;
END;
$$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false);

SELECT public.create_sales_invoice(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'C001'),
  '2026-12-12', '2026-12-31', 'USD', 4.5, 'exclusive', 0,
  jsonb_build_array(jsonb_build_object('description', 'Export', 'quantity', '1', 'unit_price', '100', 'classification_code', '022'))
);
SELECT public.post_sales_invoice(id)
FROM public.sales_invoices
WHERE company_id = (SELECT company_a FROM p2) AND currency = 'USD' AND status = 'draft';

DO $$
DECLARE
  v_functional numeric(20,4);
BEGIN
  SELECT functional_total INTO v_functional FROM public.sales_invoices WHERE currency = 'USD' AND company_id = (SELECT company_a FROM p2);
  IF v_functional <> 450.0000 THEN
    RAISE EXCEPTION 'foreign currency functional total expected 450, got %', v_functional;
  END IF;
END;
$$;

SELECT public.lock_fiscal_period(id)
FROM public.fiscal_periods
WHERE company_id = (SELECT company_a FROM p2) AND period_number = 8;

SELECT public.create_sales_invoice(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'C001'),
  '2026-11-15', '2026-11-30', 'MYR', 1, 'exclusive', 0,
  '[{"description":"Locked","quantity":"1","unit_price":"10"}]'::jsonb
);

DO $$
BEGIN
  BEGIN
    PERFORM public.post_sales_invoice(id)
    FROM public.sales_invoices
    WHERE company_id = (SELECT company_a FROM p2) AND status = 'draft';
    RAISE EXCEPTION 'locked period invoice post should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'locked period invoice post should have failed' THEN RAISE; END IF;
  END;
END;
$$;

SELECT public.unlock_fiscal_period(id)
FROM public.fiscal_periods
WHERE company_id = (SELECT company_a FROM p2) AND period_number = 8;

SELECT public.cancel_sales_invoice(id)
FROM public.sales_invoices
WHERE company_id = (SELECT company_a FROM p2) AND status = 'draft';

SELECT public.create_credit_note(
  (SELECT id FROM public.sales_invoices WHERE invoice_number = 'INV-000001'),
  '2026-12-15',
  '[{"description":"Partial credit","quantity":"1","amount":"106","tax_amount":"6"}]'::jsonb
);
SELECT public.post_credit_note(id)
FROM public.sales_credit_notes
WHERE company_id = (SELECT company_a FROM p2) AND status = 'draft';

DO $$
DECLARE
  v_outstanding numeric(20,4);
  v_tax_debit numeric(20,4);
BEGIN
  SELECT outstanding_amount INTO v_outstanding FROM public.sales_invoices WHERE invoice_number = 'INV-000001';
  IF v_outstanding <> 424.0000 THEN
    RAISE EXCEPTION 'partial credit expected outstanding 424, got %', v_outstanding;
  END IF;
  SELECT jl.debit INTO v_tax_debit
  FROM public.sales_credit_notes cn
  JOIN public.journal_lines jl ON jl.journal_id = cn.journal_id
  JOIN public.chart_of_accounts a ON a.id = jl.account_id
  WHERE cn.company_id = (SELECT company_a FROM p2) AND a.code = '2100';
  IF v_tax_debit <> 6.0000 THEN
    RAISE EXCEPTION 'credit note tax reversal expected 6, got %', v_tax_debit;
  END IF;
  BEGIN
    PERFORM public.create_credit_note(
      (SELECT id FROM public.sales_invoices WHERE invoice_number = 'INV-000001'),
      '2026-12-16',
      '[{"description":"Too much","quantity":"1","amount":"500","tax_amount":"0"}]'::jsonb
    );
    PERFORM public.post_credit_note(id)
    FROM public.sales_credit_notes WHERE company_id = (SELECT company_a FROM p2) AND status = 'draft';
    RAISE EXCEPTION 'excess credit should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'excess credit should have failed' THEN RAISE; END IF;
  END;
END;
$$;

SELECT public.create_debit_note(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'C001'),
  '2026-12-16',
  '[{"description":"Freight","amount":"50","tax_amount":"0"}]'::jsonb,
  (SELECT id FROM public.sales_invoices WHERE invoice_number = 'INV-000001')
);
SELECT public.post_debit_note(id)
FROM public.sales_debit_notes
WHERE company_id = (SELECT company_a FROM p2) AND status = 'draft';

DO $$
DECLARE
  v_outstanding numeric(20,4);
BEGIN
  SELECT outstanding_amount INTO v_outstanding FROM public.sales_invoices WHERE invoice_number = 'INV-000001';
  IF v_outstanding <> 474.0000 THEN
    RAISE EXCEPTION 'debit note expected outstanding 474, got %', v_outstanding;
  END IF;
END;
$$;

SELECT public.create_customer_receipt(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'C001'),
  '2026-12-18', 'bank', 100, 'MYR', 1
);
SELECT public.post_customer_receipt(id)
FROM public.customer_receipts
WHERE company_id = (SELECT company_a FROM p2) AND status = 'draft';

DO $$
DECLARE
  v_ar numeric(20,4);
  v_adv numeric(20,4);
BEGIN
  SELECT COALESCE(sum(jl.credit), 0) INTO v_adv
  FROM public.customer_receipts r
  JOIN public.journal_lines jl ON jl.journal_id = r.journal_id
  JOIN public.chart_of_accounts a ON a.id = jl.account_id
  WHERE r.company_id = (SELECT company_a FROM p2) AND a.code = '2200';
  SELECT COALESCE(sum(jl.credit), 0) INTO v_ar
  FROM public.customer_receipts r
  JOIN public.journal_lines jl ON jl.journal_id = r.journal_id
  JOIN public.chart_of_accounts a ON a.id = jl.account_id
  WHERE r.company_id = (SELECT company_a FROM p2) AND a.code = '1100';
  IF v_adv <> 100.0000 OR v_ar <> 0 THEN
    RAISE EXCEPTION 'unallocated receipt must credit advances, not receivables';
  END IF;
  BEGIN
    PERFORM public.post_customer_receipt(id)
    FROM public.customer_receipts WHERE company_id = (SELECT company_a FROM p2) AND status = 'posted';
    RAISE EXCEPTION 'duplicate receipt posting should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'duplicate receipt posting should have failed' THEN RAISE; END IF;
  END;
END;
$$;

SELECT public.allocate_customer_receipt(
  (SELECT id FROM public.customer_receipts WHERE company_id = (SELECT company_a FROM p2) AND status = 'posted'),
  (SELECT id FROM public.sales_invoices WHERE invoice_number = 'INV-000001'),
  40
);

DO $$
BEGIN
  BEGIN
    PERFORM public.allocate_customer_receipt(
      (SELECT id FROM public.customer_receipts WHERE company_id = (SELECT company_a FROM p2) AND status = 'posted'),
      (SELECT id FROM public.sales_invoices WHERE invoice_number = 'INV-000001'),
      100
    );
    RAISE EXCEPTION 'over-allocation should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'over-allocation should have failed' THEN RAISE; END IF;
  END;
END;
$$;

SELECT public.create_customer_receipt(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'C001'),
  '2026-12-19', 'online', 60, 'MYR', 1
);
SELECT public.post_customer_receipt(id)
FROM public.customer_receipts
WHERE company_id = (SELECT company_a FROM p2) AND status = 'draft';
SELECT public.create_customer_refund(
  (SELECT id FROM public.customer_receipts WHERE company_id = (SELECT company_a FROM p2) AND amount = 60),
  '2026-12-20',
  60
);
SELECT public.post_customer_refund(id)
FROM public.customer_refunds
WHERE company_id = (SELECT company_a FROM p2) AND status = 'draft';

DO $$
DECLARE
  v_closing numeric(20,4);
  v_aging numeric(20,4);
  v_control numeric(20,4);
  v_usd_outstanding numeric(20,4);
BEGIN
  SELECT balance INTO v_closing
  FROM public.customer_statement(
    (SELECT company_a FROM p2),
    (SELECT id FROM public.customers WHERE customer_code = 'C001'),
    '2026-12-01', '2026-12-31'
  )
  ORDER BY entry_date DESC, document_number DESC
  LIMIT 1;

  SELECT COALESCE(sum(functional_outstanding), 0) INTO v_aging
  FROM public.ar_aging((SELECT company_a FROM p2), '2026-12-31');
  v_control := public.ar_control_balance((SELECT company_a FROM p2), '2026-12-31');
  SELECT outstanding_amount INTO v_usd_outstanding
  FROM public.sales_invoices WHERE company_id = (SELECT company_a FROM p2) AND currency = 'USD';

  IF v_control <> v_aging THEN
    RAISE EXCEPTION 'aging functional outstanding % does not match AR control %', v_aging, v_control;
  END IF;
  IF v_usd_outstanding <> 100.0000 THEN
    RAISE EXCEPTION 'USD invoice outstanding expected 100';
  END IF;
  IF v_closing IS NULL THEN
    RAISE EXCEPTION 'customer statement returned no closing balance';
  END IF;
END;
$$;

SELECT public.set_customer_status((SELECT id FROM public.customers WHERE customer_code = 'C001'), 'suspended');
DO $$
BEGIN
  BEGIN
    PERFORM public.create_sales_invoice(
      (SELECT company_a FROM p2),
      (SELECT id FROM public.customers WHERE customer_code = 'C001'),
      '2026-12-21', '2026-12-31', 'MYR', 1, 'exclusive', 0,
      '[{"description":"Blocked","quantity":"1","unit_price":"10"}]'::jsonb
    );
    RAISE EXCEPTION 'inactive customer invoice should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'inactive customer invoice should have failed' THEN RAISE; END IF;
  END;
END;
$$;
SELECT public.set_customer_status((SELECT id FROM public.customers WHERE customer_code = 'C001'), 'active');

SELECT public.queue_myinvois_submission(
  (SELECT company_a FROM p2), 'sales_invoice',
  (SELECT id FROM public.sales_invoices WHERE invoice_number = 'INV-000001'),
  'sandbox'
);

DO $$
DECLARE
  v_id uuid;
  v_status text;
  v_invoice_status text;
BEGIN
  SELECT id, status INTO v_id, v_status
  FROM public.ar_myinvois_submissions
  WHERE company_id = (SELECT company_a FROM p2) AND source_type = 'sales_invoice';
  IF v_status <> 'queued' THEN RAISE EXCEPTION 'MyInvois submission was not queued'; END IF;

  PERFORM public.record_myinvois_result(v_id, 'failed', NULL, NULL, NULL, 'sandbox timeout', '{"error":"timeout"}'::jsonb);
  PERFORM public.queue_myinvois_submission(
    (SELECT company_a FROM p2), 'sales_invoice',
    (SELECT source_id FROM public.ar_myinvois_submissions WHERE id = v_id),
    'sandbox'
  );

  BEGIN
    PERFORM public.record_myinvois_result(v_id, 'valid', NULL, NULL);
    RAISE EXCEPTION 'valid without LHDN identifiers should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'valid without LHDN identifiers should have failed' THEN RAISE; END IF;
  END;

  PERFORM public.record_myinvois_result(v_id, 'submitted', 'UUIDSANDBOX1', NULL, 'SUBMISSIONUID1', NULL, '{"status":"Submitted"}'::jsonb);
  BEGIN
    PERFORM public.queue_myinvois_submission(
      (SELECT company_a FROM p2), 'sales_invoice',
      (SELECT source_id FROM public.ar_myinvois_submissions WHERE id = v_id),
      'sandbox'
    );
    RAISE EXCEPTION 'duplicate MyInvois submission should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'duplicate MyInvois submission should have failed' THEN RAISE; END IF;
  END;

  PERFORM public.record_myinvois_result(v_id, 'valid', 'UUIDSANDBOX1', 'LONGSANDBOX1', 'SUBMISSIONUID1', NULL, '{"status":"Valid"}'::jsonb);
  SELECT myinvois_status, status INTO v_status, v_invoice_status
  FROM public.sales_invoices WHERE invoice_number = 'INV-000001';
  IF v_status <> 'valid' OR v_invoice_status = 'draft' THEN
    RAISE EXCEPTION 'MyInvois valid status was not stored separately from posting';
  END IF;

  PERFORM public.record_myinvois_result(v_id, 'cancelled', 'UUIDSANDBOX1', 'LONGSANDBOX1', 'SUBMISSIONUID1', 'cancelled by issuer', '{"status":"Cancelled"}'::jsonb);
END;
$$;

SELECT public.record_myinvois_result(
  (SELECT id FROM public.ar_myinvois_submissions WHERE company_id = (SELECT company_a FROM p2)),
  'invalid', NULL, NULL, NULL, 'rejected by LHDN', '{"status":"Invalid"}'::jsonb
);

SELECT public.create_sales_invoice(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'C001'),
  '2026-12-22', '2027-01-21', 'MYR', 1, 'exclusive', 10,
  '[{"description":"Discounted","quantity":"1","unit_price":"100"}]'::jsonb
);

DO $$
DECLARE
  v_total numeric(20,4);
BEGIN
  SELECT total INTO v_total
  FROM public.sales_invoices
  WHERE company_id = (SELECT company_a FROM p2) AND document_discount = 10 AND status = 'draft';
  IF v_total <> 90.0000 THEN
    RAISE EXCEPTION 'document discount expected total 90, got %', v_total;
  END IF;
  PERFORM public.cancel_sales_invoice(id)
  FROM public.sales_invoices
  WHERE company_id = (SELECT company_a FROM p2) AND document_discount = 10 AND status = 'draft';
END;
$$;

SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000003', false);
SELECT public.create_fiscal_year((SELECT company_b FROM p2), 2026);
RESET ROLE;

INSERT INTO public.chart_of_accounts (company_id, code, name, account_type_code, normal_balance, is_postable)
SELECT (SELECT company_b FROM p2), v.code, v.name, v.typ, v.nb, true
FROM (VALUES
  ('1100','Trade receivables','receivable','debit'),
  ('1000','Bank','bank','debit'),
  ('2200','Customer advances','current_liability','credit'),
  ('3000','Opening equity','equity','credit'),
  ('4000','Sales revenue','operating_revenue','credit')
) AS v(code, name, typ, nb);

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000003', false);
SELECT public.configure_ar_settings(
  (SELECT company_b FROM p2),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_b FROM p2) AND code = '1100'),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_b FROM p2) AND code = '4000'),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_b FROM p2) AND code = '1000'),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_b FROM p2) AND code = '2200'),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_b FROM p2) AND code = '3000')
);
SELECT public.create_customer((SELECT company_b FROM p2), 'B001', 'Opening customer', 'business');
SELECT public.import_customer_opening_balances(
  (SELECT company_b FROM p2),
  (SELECT id FROM public.fiscal_years WHERE company_id = (SELECT company_b FROM p2)),
  '2026-04-01',
  'legacy-ar-extract',
  jsonb_build_array(jsonb_build_object(
    'customer_id', (SELECT id FROM public.customers WHERE company_id = (SELECT company_b FROM p2) AND customer_code = 'B001'),
    'invoice_reference', 'OPEN-B001',
    'amount', '250.0000',
    'due_date', '2026-04-15'
  ))
);

DO $$
BEGIN
  BEGIN
    PERFORM public.import_customer_opening_balances(
      (SELECT company_b FROM p2),
      (SELECT id FROM public.fiscal_years WHERE company_id = (SELECT company_b FROM p2)),
      '2026-04-01',
      'duplicate',
      '[]'::jsonb
    );
    RAISE EXCEPTION 'duplicate opening import should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'duplicate opening import should have failed' THEN RAISE; END IF;
  END;
END;
$$;

SELECT public.post_customer_opening_balances(id)
FROM public.customer_opening_batches
WHERE company_id = (SELECT company_b FROM p2);

DO $$
DECLARE
  v_outstanding numeric(20,4);
  v_control numeric(20,4);
BEGIN
  SELECT outstanding_amount INTO v_outstanding
  FROM public.sales_invoices
  WHERE company_id = (SELECT company_b FROM p2) AND invoice_number = 'OPEN-B001';
  v_control := public.ar_control_balance((SELECT company_b FROM p2), '2026-04-01');
  IF v_outstanding <> 250.0000 OR v_control <> 250.0000 THEN
    RAISE EXCEPTION 'opening balance expected 250, invoice % control %', v_outstanding, v_control;
  END IF;
  BEGIN
    PERFORM public.post_customer_opening_balances(id)
    FROM public.customer_opening_batches WHERE company_id = (SELECT company_b FROM p2);
    RAISE EXCEPTION 'duplicate opening post should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'duplicate opening post should have failed' THEN RAISE; END IF;
  END;
END;
$$;

RESET ROLE;
