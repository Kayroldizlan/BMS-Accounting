-- Phase 3 AP remediation assertions. Disposable database only.

GRANT authenticated TO postgres;
CREATE TEMP TABLE p3 AS
SELECT
  (SELECT id FROM public.companies WHERE legal_name = 'Phase Three A') AS company_a,
  (SELECT id FROM public.companies WHERE legal_name = 'Phase Three B') AS company_b;
GRANT SELECT ON p3 TO authenticated;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false);

INSERT INTO public.tax_codes (company_id, code, name, rate)
SELECT (SELECT company_a FROM p3), v.code, v.name, v.rate
FROM (VALUES ('SST6', 'SST 6%', 0.06), ('SST8', 'SST 8%', 0.08)) AS v(code, name, rate);

CREATE OR REPLACE FUNCTION pg_temp.assert_journal_balanced(p_journal uuid)
RETURNS void
LANGUAGE plpgsql
AS $$
DECLARE
  v_debit numeric(20,4);
  v_credit numeric(20,4);
BEGIN
  SELECT COALESCE(sum(debit), 0), COALESCE(sum(credit), 0) INTO v_debit, v_credit
  FROM public.journal_lines WHERE journal_id = p_journal;
  IF v_debit <> v_credit OR v_debit <= 0 THEN
    RAISE EXCEPTION 'journal % is unbalanced: % %', p_journal, v_debit, v_credit;
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION pg_temp.post_adjustment(
  p_type text,
  p_mode text,
  p_amount text,
  p_tax_code text,
  p_tax_amount text,
  p_key text
)
RETURNS uuid
LANGUAGE plpgsql
AS $$
DECLARE
  v_id uuid;
  v_result jsonb;
  v_line jsonb;
BEGIN
  v_line := jsonb_build_object(
    'description', p_key,
    'amount', p_amount,
    'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '6000')
  );
  IF p_tax_code IS NOT NULL THEN
    v_line := v_line || jsonb_build_object(
      'tax_code_id', (SELECT id FROM public.tax_codes WHERE company_id = (SELECT company_a FROM p3) AND code = p_tax_code)
    );
  END IF;
  IF p_tax_amount IS NOT NULL THEN
    v_line := v_line || jsonb_build_object('tax_amount', p_tax_amount);
  END IF;
  v_id := public.create_supplier_adjustment(
    (SELECT company_a FROM p3),
    (SELECT id FROM public.suppliers WHERE supplier_code = 'S001' AND company_id = (SELECT company_a FROM p3)),
    p_type, '2026-12-20', jsonb_build_array(v_line), NULL, 'MYR', 1, p_mode
  );
  v_result := public.post_supplier_adjustment_result(v_id, p_key);
  IF v_result ->> 'outcome' <> 'posted' THEN
    RAISE EXCEPTION 'adjustment % failed: %', p_key, v_result;
  END IF;
  PERFORM pg_temp.assert_journal_balanced((SELECT journal_id FROM public.supplier_adjustments WHERE id = v_id));
  RETURN v_id;
END;
$$;
GRANT EXECUTE ON FUNCTION pg_temp.assert_journal_balanced(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION pg_temp.post_adjustment(text, text, text, text, text, text) TO authenticated;

DO $$
DECLARE
  v_id uuid;
  v_note public.supplier_adjustments%ROWTYPE;
  v_error text;
  v_replay jsonb;
BEGIN
  v_id := pg_temp.post_adjustment('supplier_credit_note', 'exclusive', '100', 'SST6', '6', 'scn-ex');
  SELECT * INTO v_note FROM public.supplier_adjustments WHERE id = v_id;
  IF v_note.subtotal <> 100 OR v_note.tax_total <> 6 OR v_note.total <> 106 OR v_note.outstanding_amount <> 106 THEN
    RAISE EXCEPTION 'tax-exclusive credit note totals were % % %', v_note.subtotal, v_note.tax_total, v_note.total;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.journal_lines jl JOIN public.chart_of_accounts a ON a.id = jl.account_id
    WHERE jl.journal_id = v_note.journal_id AND a.code = '2100' AND jl.debit = 106
  ) THEN
    RAISE EXCEPTION 'tax-exclusive credit note did not debit AP for the gross amount';
  END IF;

  v_id := pg_temp.post_adjustment('supplier_credit_note', 'inclusive', '106', 'SST6', '6', 'scn-in');
  SELECT * INTO v_note FROM public.supplier_adjustments WHERE id = v_id;
  IF v_note.subtotal <> 100 OR v_note.tax_total <> 6 OR v_note.total <> 106 THEN
    RAISE EXCEPTION 'tax-inclusive credit note extracted tax incorrectly: % % %', v_note.subtotal, v_note.tax_total, v_note.total;
  END IF;

  v_id := pg_temp.post_adjustment('supplier_debit_note', 'exclusive', '50', 'SST6', '3', 'sdn-ex');
  SELECT * INTO v_note FROM public.supplier_adjustments WHERE id = v_id;
  IF v_note.total <> 53 OR v_note.outstanding_amount <> 53 THEN
    RAISE EXCEPTION 'tax-exclusive debit note gross was %', v_note.total;
  END IF;

  v_id := pg_temp.post_adjustment('supplier_debit_note', 'inclusive', '54', 'SST8', NULL, 'sdn-in');
  SELECT * INTO v_note FROM public.supplier_adjustments WHERE id = v_id;
  IF v_note.total <> 54 OR v_note.subtotal + v_note.tax_total <> 54 THEN
    RAISE EXCEPTION 'tax-inclusive debit note gross was not preserved';
  END IF;

  v_id := pg_temp.post_adjustment('supplier_credit_note', 'exclusive', '12', NULL, '0', 'scn-zero');
  SELECT * INTO v_note FROM public.supplier_adjustments WHERE id = v_id;
  IF v_note.tax_total <> 0 OR v_note.total <> 12 THEN
    RAISE EXCEPTION 'zero-tax credit note changed the payable';
  END IF;

  v_id := public.create_supplier_adjustment(
    (SELECT company_a FROM p3),
    (SELECT id FROM public.suppliers WHERE supplier_code = 'S001' AND company_id = (SELECT company_a FROM p3)),
    'supplier_debit_note', '2026-12-20',
    jsonb_build_array(
      jsonb_build_object(
        'description', 'Rate A', 'amount', '100', 'tax_code_id',
        (SELECT id FROM public.tax_codes WHERE company_id = (SELECT company_a FROM p3) AND code = 'SST6'),
        'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '6000')
      ),
      jsonb_build_object(
        'description', 'Rate B', 'amount', '100', 'tax_code_id',
        (SELECT id FROM public.tax_codes WHERE company_id = (SELECT company_a FROM p3) AND code = 'SST8'),
        'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '6000')
      )
    ),
    NULL, 'MYR', 1, 'exclusive'
  );
  v_replay := public.post_supplier_adjustment_result(v_id, 'sdn-multi');
  IF v_replay ->> 'outcome' <> 'posted' THEN RAISE EXCEPTION 'multi-rate debit note failed: %', v_replay; END IF;
  SELECT * INTO v_note FROM public.supplier_adjustments WHERE id = v_id;
  IF v_note.tax_total <> 14 OR v_note.total <> 214 THEN
    RAISE EXCEPTION 'multiple tax rates totalled incorrectly: % %', v_note.tax_total, v_note.total;
  END IF;
  PERFORM pg_temp.assert_journal_balanced(v_note.journal_id);
  v_replay := public.post_supplier_adjustment_result(v_id, 'sdn-multi');
  IF v_replay ->> 'outcome' <> 'replayed' THEN RAISE EXCEPTION 'duplicate adjustment posting was not replayed: %', v_replay; END IF;

  v_id := pg_temp.post_adjustment('supplier_credit_note', 'exclusive', '33.33', 'SST6', NULL, 'scn-round');
  SELECT * INTO v_note FROM public.supplier_adjustments WHERE id = v_id;
  IF v_note.tax_total <> 1.9998 OR v_note.total <> 35.3298 THEN
    RAISE EXCEPTION 'rounded exclusive tax was % %', v_note.tax_total, v_note.total;
  END IF;

  BEGIN
    PERFORM public.create_supplier_adjustment(
      (SELECT company_a FROM p3),
      (SELECT id FROM public.suppliers WHERE supplier_code = 'S001' AND company_id = (SELECT company_a FROM p3)),
      'supplier_credit_note', '2026-12-20',
      jsonb_build_array(jsonb_build_object(
        'description', 'Bad tax', 'amount', '100', 'tax_amount', '5',
        'tax_code_id', (SELECT id FROM public.tax_codes WHERE company_id = (SELECT company_a FROM p3) AND code = 'SST6'),
        'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '6000')
      )),
      NULL, 'MYR', 1, 'exclusive'
    );
    RAISE EXCEPTION 'invalid tax amount should have failed';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'invalid tax amount should have failed' THEN RAISE; END IF;
    IF v_error <> 'supplied tax amount does not match the configured tax calculation' THEN
      RAISE EXCEPTION 'invalid tax failed for the wrong reason: %', v_error;
    END IF;
  END;
END;
$$;

-- Purchase-order bill ownership.
SELECT public.create_supplier((SELECT company_a FROM p3), 'S002', 'Supplier Two', NULL, NULL, NULL, 'MYR', 0, NULL);
SELECT public.create_purchase_order(
  (SELECT company_a FROM p3),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'S001' AND company_id = (SELECT company_a FROM p3)),
  '2026-12-21',
  '[{"description":"Owner line","quantity":"5","unit_price":"4"}]'::jsonb
);
SELECT public.approve_purchase_order(id) FROM public.purchase_orders WHERE order_date = '2026-12-21' AND company_id = (SELECT company_a FROM p3);
SELECT public.send_purchase_order(id) FROM public.purchase_orders WHERE order_date = '2026-12-21' AND company_id = (SELECT company_a FROM p3);
SELECT public.create_purchase_order(
  (SELECT company_a FROM p3),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'S001' AND company_id = (SELECT company_a FROM p3)),
  '2026-12-21',
  '[{"description":"Other PO","quantity":"5","unit_price":"4"}]'::jsonb
);
SELECT public.approve_purchase_order(id)
FROM public.purchase_orders
WHERE company_id = (SELECT company_a FROM p3) AND status = 'draft' AND order_date = '2026-12-21';
SELECT public.create_goods_received_note(
  (SELECT id FROM public.purchase_orders WHERE company_id = (SELECT company_a FROM p3) AND description IS NULL AND order_date = '2026-12-21' AND status = 'sent' LIMIT 1),
  '2026-12-21',
  jsonb_build_array(jsonb_build_object(
    'purchase_order_line_id', (
      SELECT l.id FROM public.purchase_order_lines l
      JOIN public.purchase_orders p ON p.id = l.purchase_order_id
      WHERE p.company_id = (SELECT company_a FROM p3) AND p.order_date = '2026-12-21' AND p.status = 'sent' AND l.description = 'Owner line'
    ),
    'received_quantity', '5', 'accepted_quantity', '5', 'rejected_quantity', '0'
  ))
);
SELECT public.post_goods_received_note_result(id, 'grn-owner')
FROM public.goods_received_notes WHERE receipt_date = '2026-12-21' AND company_id = (SELECT company_a FROM p3);

SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000002', false);
SELECT public.create_fiscal_year((SELECT company_b FROM p3), 2026);
INSERT INTO public.chart_of_accounts (company_id, code, name, account_type_code, normal_balance, is_postable)
SELECT (SELECT company_b FROM p3), v.code, v.name, v.typ, v.nb, true
FROM (VALUES
  ('2100','Accounts payable','payable','credit'),
  ('1400','Supplier advances','current_asset','debit'),
  ('1000','Bank','bank','debit'),
  ('3000','Opening equity','equity','credit'),
  ('6000','Purchases','operating_expense','debit')
) AS v(code, name, typ, nb);
SELECT public.configure_ap_settings(
  (SELECT company_b FROM p3),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_b FROM p3) AND code = '2100'),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_b FROM p3) AND code = '1400'),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_b FROM p3) AND code = '1000'),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_b FROM p3) AND code = '3000')
);
SELECT public.create_supplier((SELECT company_b FROM p3), 'SB1', 'Other company supplier');
SELECT public.create_purchase_order(
  (SELECT company_b FROM p3),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'SB1' AND company_id = (SELECT company_b FROM p3)),
  '2026-12-21',
  '[{"description":"Foreign line","quantity":"2","unit_price":"9"}]'::jsonb
);
SELECT public.approve_purchase_order(id) FROM public.purchase_orders WHERE company_id = (SELECT company_b FROM p3);
SELECT public.send_purchase_order(id) FROM public.purchase_orders WHERE company_id = (SELECT company_b FROM p3);
CREATE TEMP TABLE p3foreign AS
SELECT
  (SELECT id FROM public.purchase_orders WHERE company_id = (SELECT company_b FROM p3)) AS foreign_po,
  (SELECT id FROM public.purchase_order_lines WHERE company_id = (SELECT company_b FROM p3)) AS foreign_line,
  (SELECT invoiced_quantity FROM public.purchase_order_lines WHERE company_id = (SELECT company_b FROM p3)) AS foreign_invoiced;

SELECT set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false);

CREATE TEMP TABLE p3po AS
SELECT
  (SELECT p.id FROM public.purchase_orders p
    JOIN public.purchase_order_lines l ON l.purchase_order_id = p.id
    WHERE p.company_id = (SELECT company_a FROM p3) AND l.description = 'Owner line') AS owner_po,
  (SELECT l.id FROM public.purchase_order_lines l
    JOIN public.purchase_orders p ON p.id = l.purchase_order_id
    WHERE p.company_id = (SELECT company_a FROM p3) AND l.description = 'Owner line') AS owner_line,
  (SELECT l.id FROM public.purchase_order_lines l
    JOIN public.purchase_orders p ON p.id = l.purchase_order_id
    WHERE p.company_id = (SELECT company_a FROM p3) AND l.description = 'Other PO') AS other_line,
  (SELECT p.id FROM public.purchase_orders p
    JOIN public.purchase_order_lines l ON l.purchase_order_id = p.id
    WHERE p.company_id = (SELECT company_a FROM p3) AND l.description = 'Other PO') AS other_po;
GRANT SELECT ON p3po TO authenticated;

SELECT public.create_supplier_bill(
  (SELECT company_a FROM p3),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'S001' AND company_id = (SELECT company_a FROM p3)),
  'PO-OK', '2026-12-21', '2026-12-21', '2027-01-20',
  jsonb_build_array(jsonb_build_object(
    'description', 'Owner line', 'quantity', '2', 'unit_price', '4',
    'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '6000'),
    'purchase_order_line_id', (SELECT owner_line FROM p3po)
  )),
  'MYR', 1, 'exclusive', (SELECT owner_po FROM p3po)
);

DO $$
DECLARE
  v_result jsonb;
  v_before numeric(20,4);
  v_error text;
BEGIN
  v_result := public.post_supplier_bill_result(
    (SELECT id FROM public.supplier_bills WHERE supplier_invoice_number = 'PO-OK'), 'po-ok'
  );
  IF v_result ->> 'outcome' <> 'posted' THEN RAISE EXCEPTION 'valid PO bill failed: %', v_result; END IF;

  SELECT invoiced_quantity INTO v_before FROM public.purchase_order_lines WHERE id = (SELECT other_line FROM p3po);
  PERFORM public.create_supplier_bill(
    (SELECT company_a FROM p3),
    (SELECT id FROM public.suppliers WHERE supplier_code = 'S001' AND company_id = (SELECT company_a FROM p3)),
    'PO-OTHER-LINE', '2026-12-21', '2026-12-21', '2027-01-20',
    jsonb_build_array(jsonb_build_object(
      'description', 'Wrong line', 'quantity', '1', 'unit_price', '4',
      'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '6000'),
      'purchase_order_line_id', (SELECT other_line FROM p3po)
    )),
    'MYR', 1, 'exclusive', (SELECT owner_po FROM p3po)
  );
  v_result := public.post_supplier_bill_result(
    (SELECT id FROM public.supplier_bills WHERE supplier_invoice_number = 'PO-OTHER-LINE'), 'po-other-line'
  );
  IF v_result ->> 'outcome' <> 'rejected' THEN RAISE EXCEPTION 'foreign PO line was not rejected: %', v_result; END IF;
  IF (SELECT invoiced_quantity FROM public.purchase_order_lines WHERE id = (SELECT other_line FROM p3po)) <> v_before THEN
    RAISE EXCEPTION 'rejected PO line changed invoiced quantity';
  END IF;

  PERFORM public.create_supplier_bill(
    (SELECT company_a FROM p3),
    (SELECT id FROM public.suppliers WHERE supplier_code = 'S002' AND company_id = (SELECT company_a FROM p3)),
    'PO-OTHER-SUP', '2026-12-21', '2026-12-21', '2027-01-20',
    jsonb_build_array(jsonb_build_object(
      'description', 'Wrong supplier', 'quantity', '1', 'unit_price', '4',
      'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '6000'),
      'purchase_order_line_id', (SELECT owner_line FROM p3po)
    )),
    'MYR', 1, 'exclusive', (SELECT owner_po FROM p3po)
  );
  v_result := public.post_supplier_bill_result(
    (SELECT id FROM public.supplier_bills WHERE supplier_invoice_number = 'PO-OTHER-SUP'), 'po-other-sup'
  );
  IF v_result ->> 'outcome' <> 'rejected' OR v_result ->> 'reason' <> 'purchase order supplier does not match the bill' THEN
    RAISE EXCEPTION 'cross-supplier PO bill was not rejected: %', v_result;
  END IF;

  BEGIN
    PERFORM public.create_supplier_bill(
      (SELECT company_a FROM p3),
      (SELECT id FROM public.suppliers WHERE supplier_code = 'S001' AND company_id = (SELECT company_a FROM p3)),
      'PO-MISSING', '2026-12-21', '2026-12-21', '2027-01-20',
      jsonb_build_array(jsonb_build_object(
        'description', 'Missing line', 'quantity', '1', 'unit_price', '4',
        'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '6000'),
        'purchase_order_line_id', 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'
      )),
      'MYR', 1, 'exclusive', (SELECT owner_po FROM p3po)
    );
    RAISE EXCEPTION 'missing PO line should have failed';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'missing PO line should have failed' THEN RAISE; END IF;
    IF v_error NOT LIKE '%purchase_order_line_id%' AND v_error NOT LIKE '%foreign key%' THEN
      RAISE EXCEPTION 'missing PO line failed for the wrong reason: %', v_error;
    END IF;
  END;
  IF (SELECT invoiced_quantity FROM public.purchase_order_lines WHERE id = (SELECT owner_line FROM p3po)) <> 2 THEN
    RAISE EXCEPTION 'missing PO line changed invoiced quantity';
  END IF;

  PERFORM public.create_supplier_bill(
    (SELECT company_a FROM p3),
    (SELECT id FROM public.suppliers WHERE supplier_code = 'S001' AND company_id = (SELECT company_a FROM p3)),
    'PO-OVER', '2026-12-21', '2026-12-21', '2027-01-20',
    jsonb_build_array(jsonb_build_object(
      'description', 'Over invoice', 'quantity', '4', 'unit_price', '4',
      'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '6000'),
      'purchase_order_line_id', (SELECT owner_line FROM p3po)
    )),
    'MYR', 1, 'exclusive', (SELECT owner_po FROM p3po)
  );
  v_result := public.post_supplier_bill_result(
    (SELECT id FROM public.supplier_bills WHERE supplier_invoice_number = 'PO-OVER'), 'po-over'
  );
  IF v_result ->> 'outcome' <> 'rejected' OR v_result ->> 'reason' <> 'bill quantity exceeds the received quantity' THEN
    RAISE EXCEPTION 'over-invoice was not rejected: %', v_result;
  END IF;
  IF (SELECT invoiced_quantity FROM public.purchase_order_lines WHERE id = (SELECT owner_line FROM p3po)) <> 2 THEN
    RAISE EXCEPTION 'rejected over-invoice changed invoiced quantity';
  END IF;
END;
$$;

DO $$
DECLARE
  v_result jsonb;
  v_foreign_po uuid;
  v_foreign_line uuid;
  v_before numeric(20,4);
BEGIN
  SELECT foreign_po, foreign_line, foreign_invoiced INTO v_foreign_po, v_foreign_line, v_before FROM p3foreign;
  PERFORM public.create_supplier_bill(
    (SELECT company_a FROM p3),
    (SELECT id FROM public.suppliers WHERE supplier_code = 'S001' AND company_id = (SELECT company_a FROM p3)),
    'PO-CROSS', '2026-12-21', '2026-12-21', '2027-01-20',
    jsonb_build_array(jsonb_build_object(
      'description', 'Cross company', 'quantity', '1', 'unit_price', '9',
      'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '6000'),
      'purchase_order_line_id', v_foreign_line
    )),
    'MYR', 1, 'exclusive', v_foreign_po
  );
  v_result := public.post_supplier_bill_result(
    (SELECT id FROM public.supplier_bills WHERE supplier_invoice_number = 'PO-CROSS'), 'po-cross'
  );
  IF v_result ->> 'outcome' <> 'rejected' THEN RAISE EXCEPTION 'cross-company PO bill was not rejected: %', v_result; END IF;
  PERFORM set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000002', false);
  IF (SELECT invoiced_quantity FROM public.purchase_order_lines WHERE id = v_foreign_line) <> v_before THEN
    RAISE EXCEPTION 'cross-company rejection changed the other company quantity';
  END IF;
  PERFORM set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false);
END;
$$;

-- Credit notes, aging, requisitions, credit limits, and reversals continue below.

DO $$
DECLARE
  v_bill uuid;
  v_credit uuid;
  v_linked uuid;
  v_result jsonb;
  v_aging record;
  v_control numeric(20,4);
  v_net numeric(20,4);
  v_before date := '2026-12-19';
BEGIN
  v_bill := public.create_supplier_bill(
    (SELECT company_a FROM p3),
    (SELECT id FROM public.suppliers WHERE supplier_code = 'S002' AND company_id = (SELECT company_a FROM p3)),
    'AGE-1', '2026-12-22', '2026-12-22', '2027-01-21',
    jsonb_build_array(jsonb_build_object(
      'description', 'Aging bill', 'quantity', '1', 'unit_price', '80',
      'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '6000')
    ))
  );
  v_result := public.post_supplier_bill_result(v_bill, 'age-bill');
  IF v_result ->> 'outcome' <> 'posted' THEN RAISE EXCEPTION 'aging bill failed: %', v_result; END IF;

  v_linked := public.create_supplier_adjustment(
    (SELECT company_a FROM p3),
    (SELECT id FROM public.suppliers WHERE supplier_code = 'S002' AND company_id = (SELECT company_a FROM p3)),
    'supplier_credit_note', '2026-12-22',
    jsonb_build_array(jsonb_build_object(
      'description', 'Linked credit', 'amount', '10',
      'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '6000')
    )),
    v_bill
  );
  v_result := public.post_supplier_adjustment_result(v_linked, 'age-linked');
  IF v_result ->> 'outcome' <> 'posted' THEN RAISE EXCEPTION 'linked credit failed: %', v_result; END IF;
  IF (SELECT outstanding_amount FROM public.supplier_bills WHERE id = v_bill) <> 70 THEN
    RAISE EXCEPTION 'linked credit did not reduce the bill';
  END IF;

  v_credit := public.create_supplier_adjustment(
    (SELECT company_a FROM p3),
    (SELECT id FROM public.suppliers WHERE supplier_code = 'S002' AND company_id = (SELECT company_a FROM p3)),
    'supplier_credit_note', '2026-12-22',
    jsonb_build_array(jsonb_build_object(
      'description', 'Standalone credit', 'amount', '20',
      'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '6000')
    ))
  );
  v_result := public.post_supplier_adjustment_result(v_credit, 'age-standalone');
  IF v_result ->> 'outcome' <> 'posted' THEN RAISE EXCEPTION 'standalone credit failed: %', v_result; END IF;
  IF (SELECT outstanding_amount FROM public.supplier_bills WHERE id = v_bill) <> 70 THEN
    RAISE EXCEPTION 'standalone credit was allocated automatically';
  END IF;

  SELECT * INTO v_aging FROM public.ap_aging((SELECT company_a FROM p3), '2026-12-31')
  WHERE supplier_code = 'S002';
  IF v_aging.gross_outstanding <> 70 OR v_aging.unallocated_credits <> 20 OR v_aging.allocated_credits <> 10 OR v_aging.net_ap_exposure <> 50 THEN
    RAISE EXCEPTION 'standalone credit aging was gross % credit % allocated % net %',
      v_aging.gross_outstanding, v_aging.unallocated_credits, v_aging.allocated_credits, v_aging.net_ap_exposure;
  END IF;

  v_result := public.allocate_supplier_credit_result(v_credit, v_bill, 8, 'age-partial');
  IF v_result ->> 'outcome' <> 'posted' THEN RAISE EXCEPTION 'partial credit allocation failed: %', v_result; END IF;
  SELECT * INTO v_aging FROM public.ap_aging((SELECT company_a FROM p3), '2026-12-31') WHERE supplier_code = 'S002';
  IF v_aging.unallocated_credits <> 12 OR v_aging.gross_outstanding <> 62 OR v_aging.net_ap_exposure <> 50 THEN
    RAISE EXCEPTION 'partial credit allocation aging drifted: % % %', v_aging.unallocated_credits, v_aging.gross_outstanding, v_aging.net_ap_exposure;
  END IF;

  v_result := public.allocate_supplier_credit_result(v_credit, v_bill, 12, 'age-full');
  IF v_result ->> 'outcome' <> 'posted' THEN RAISE EXCEPTION 'full credit allocation failed: %', v_result; END IF;
  SELECT * INTO v_aging FROM public.ap_aging((SELECT company_a FROM p3), '2026-12-31') WHERE supplier_code = 'S002';
  IF v_aging.unallocated_credits <> 0 OR v_aging.gross_outstanding <> 50 OR v_aging.allocated_credits <> 30 THEN
    RAISE EXCEPTION 'full credit allocation aging drifted';
  END IF;

  SELECT COALESCE(sum(net_ap_exposure), 0) INTO v_net FROM public.ap_aging((SELECT company_a FROM p3), '2026-12-31');
  v_control := public.ap_control_balance((SELECT company_a FROM p3), '2026-12-31');
  IF v_net <> v_control THEN
    RAISE EXCEPTION 'AP aging net % does not reconcile to control %', v_net, v_control;
  END IF;

  SELECT COALESCE(sum(net_ap_exposure), 0) INTO v_net FROM public.ap_aging((SELECT company_a FROM p3), v_before);
  v_control := public.ap_control_balance((SELECT company_a FROM p3), v_before);
  IF v_net <> v_control THEN
    RAISE EXCEPTION 'historical AP aging net % does not reconcile to control %', v_net, v_control;
  END IF;

  v_result := public.reverse_supplier_adjustment_result(v_credit, 'reverse standalone credit', 'age-credit-rev');
  IF v_result ->> 'outcome' <> 'reversed' THEN RAISE EXCEPTION 'credit reversal failed: %', v_result; END IF;
  SELECT * INTO v_aging FROM public.ap_aging((SELECT company_a FROM p3), '2026-12-31') WHERE supplier_code = 'S002';
  IF v_aging.unallocated_credits <> 0 OR v_aging.allocated_credits <> 10 THEN
    RAISE EXCEPTION 'reversed credit remained in aging';
  END IF;
  SELECT COALESCE(sum(net_ap_exposure), 0) INTO v_net FROM public.ap_aging((SELECT company_a FROM p3), '2026-12-31');
  v_control := public.ap_control_balance((SELECT company_a FROM p3), '2026-12-31');
  IF v_net <> v_control THEN
    RAISE EXCEPTION 'aging after credit reversal % does not reconcile to control %', v_net, v_control;
  END IF;
END;
$$;

DO $$
DECLARE
  v_req uuid;
  v_line uuid;
  v_po uuid;
  v_result jsonb;
  v_error text;
  v_supplier uuid := (SELECT id FROM public.suppliers WHERE supplier_code = 'S001' AND company_id = (SELECT company_a FROM p3));
BEGIN
  v_req := public.create_purchase_requisition(
    (SELECT company_a FROM p3), '2026-12-22',
    '[{"description":"Convert me","quantity":"10","estimated_unit_price":"3"}]'::jsonb
  );
  PERFORM public.update_purchase_requisition(
    v_req, '[{"description":"Convert me","quantity":"10","estimated_unit_price":"3"}]'::jsonb, 'Updated'
  );
  PERFORM public.submit_purchase_requisition(v_req);
  PERFORM public.approve_purchase_requisition(v_req, true, 'ok');
  SELECT id INTO v_line FROM public.purchase_requisition_lines WHERE requisition_id = v_req;

  v_result := public.convert_purchase_requisition_result(
    v_req, v_supplier, '2026-12-22',
    jsonb_build_array(jsonb_build_object(
      'description', 'Convert me', 'quantity', '4', 'unit_price', '3', 'requisition_line_id', v_line
    )),
    'conv-partial'
  );
  IF v_result ->> 'outcome' <> 'created' THEN RAISE EXCEPTION 'partial conversion failed: %', v_result; END IF;
  IF (SELECT converted_quantity FROM public.purchase_requisition_lines WHERE id = v_line) <> 4 THEN
    RAISE EXCEPTION 'partial conversion did not record converted quantity';
  END IF;
  IF (SELECT status FROM public.purchase_requisitions WHERE id = v_req) <> 'partially_converted' THEN
    RAISE EXCEPTION 'partial conversion status was not preserved';
  END IF;

  v_result := public.convert_purchase_requisition_result(
    v_req, v_supplier, '2026-12-22',
    jsonb_build_array(jsonb_build_object(
      'description', 'Convert me', 'quantity', '4', 'unit_price', '3', 'requisition_line_id', v_line
    )),
    'conv-partial'
  );
  IF v_result ->> 'outcome' <> 'replayed' THEN RAISE EXCEPTION 'duplicate conversion was not replayed: %', v_result; END IF;
  IF (SELECT converted_quantity FROM public.purchase_requisition_lines WHERE id = v_line) <> 4 THEN
    RAISE EXCEPTION 'duplicate conversion changed quantity';
  END IF;

  v_result := public.convert_purchase_requisition_result(
    v_req, v_supplier, '2026-12-23',
    jsonb_build_array(jsonb_build_object(
      'description', 'Convert me', 'quantity', '6', 'unit_price', '3', 'requisition_line_id', v_line
    )),
    'conv-rest'
  );
  IF v_result ->> 'outcome' <> 'created' THEN RAISE EXCEPTION 'second conversion failed: %', v_result; END IF;
  IF (SELECT status FROM public.purchase_requisitions WHERE id = v_req) <> 'converted_to_po' THEN
    RAISE EXCEPTION 'full conversion did not close the requisition';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.audit_events
    WHERE entity_id = v_req::text AND action = 'requisition.converted'
  ) THEN
    RAISE EXCEPTION 'requisition conversion was not audited';
  END IF;

  BEGIN
    PERFORM public.convert_purchase_requisition_result(
      v_req, v_supplier, '2026-12-23',
      jsonb_build_array(jsonb_build_object(
        'description', 'Convert me', 'quantity', '1', 'unit_price', '3', 'requisition_line_id', v_line
      )),
      'conv-over'
    );
    RAISE EXCEPTION 'over conversion should have failed';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'over conversion should have failed' THEN RAISE; END IF;
    IF v_error <> 'requisition is not open for conversion' AND v_error <> 'conversion exceeds the remaining requisition quantity' THEN
      RAISE EXCEPTION 'over conversion failed for the wrong reason: %', v_error;
    END IF;
  END;

  v_req := public.create_purchase_requisition(
    (SELECT company_a FROM p3), '2026-12-22',
    '[{"description":"Reject me","quantity":"2","estimated_unit_price":"3"}]'::jsonb
  );
  PERFORM public.submit_purchase_requisition(v_req);
  PERFORM public.approve_purchase_requisition(v_req, false, 'no');
  SELECT id INTO v_line FROM public.purchase_requisition_lines WHERE requisition_id = v_req;
  BEGIN
    PERFORM public.create_purchase_order(
      (SELECT company_a FROM p3), v_supplier, '2026-12-22',
      jsonb_build_array(jsonb_build_object(
        'description', 'Reject me', 'quantity', '2', 'unit_price', '3', 'requisition_line_id', v_line
      )),
      'MYR', 1, v_req, 'conv-rejected'
    );
    RAISE EXCEPTION 'rejected requisition conversion should have failed';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'rejected requisition conversion should have failed' THEN RAISE; END IF;
    IF v_error <> 'requisition is not open for conversion' THEN
      RAISE EXCEPTION 'rejected conversion failed for the wrong reason: %', v_error;
    END IF;
  END;

  v_po := public.create_purchase_order(
    (SELECT company_a FROM p3), v_supplier, '2026-12-22',
    '[{"description":"Cancel me","quantity":"1","unit_price":"3"}]'::jsonb
  );
  PERFORM public.submit_purchase_order(v_po);
  PERFORM public.cancel_purchase_order(v_po, 'no longer required');
  IF (SELECT status FROM public.purchase_orders WHERE id = v_po) <> 'cancelled' THEN
    RAISE EXCEPTION 'purchase order was not cancelled';
  END IF;
END;
$$;

DO $$
DECLARE
  v_bill uuid;
  v_result jsonb;
  v_error text;
BEGIN
  -- NULL limit remains unlimited.
  v_bill := public.create_supplier_bill(
    (SELECT company_a FROM p3),
    (SELECT id FROM public.suppliers WHERE supplier_code = 'S001' AND company_id = (SELECT company_a FROM p3)),
    'LIM-NULL', '2026-12-22', '2026-12-22', '2027-01-21',
    jsonb_build_array(jsonb_build_object(
      'description', 'Unlimited', 'quantity', '1', 'unit_price', '15',
      'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '6000')
    ))
  );
  v_result := public.post_supplier_bill_result(v_bill, 'lim-null');
  IF v_result ->> 'outcome' <> 'posted' THEN RAISE EXCEPTION 'NULL credit limit blocked a bill: %', v_result; END IF;

  v_bill := public.create_supplier_bill(
    (SELECT company_a FROM p3),
    (SELECT id FROM public.suppliers WHERE supplier_code = 'SZERO' AND company_id = (SELECT company_a FROM p3)),
    'LIM-ZERO', '2026-12-22', '2026-12-22', '2027-01-21',
    jsonb_build_array(jsonb_build_object(
      'description', 'Zero limit', 'quantity', '1', 'unit_price', '15',
      'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '6000')
    ))
  );
  BEGIN
    PERFORM public.post_supplier_bill_result(v_bill, 'lim-zero');
    RAISE EXCEPTION 'zero credit limit should have failed';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'zero credit limit should have failed' THEN RAISE; END IF;
    IF v_error <> 'supplier bill exceeds the supplier credit limit' THEN
      RAISE EXCEPTION 'zero credit limit failed for the wrong reason: %', v_error;
    END IF;
  END;
  IF (SELECT status FROM public.supplier_bills WHERE id = v_bill) <> 'draft' THEN
    RAISE EXCEPTION 'zero credit limit posted the bill';
  END IF;

  PERFORM public.create_supplier((SELECT company_a FROM p3), 'SPOS', 'Positive limit', NULL, NULL, NULL, 'MYR', 0, 50);
  v_bill := public.create_supplier_bill(
    (SELECT company_a FROM p3),
    (SELECT id FROM public.suppliers WHERE supplier_code = 'SPOS' AND company_id = (SELECT company_a FROM p3)),
    'LIM-OK', '2026-12-22', '2026-12-22', '2027-01-21',
    jsonb_build_array(jsonb_build_object(
      'description', 'Within limit', 'quantity', '1', 'unit_price', '40',
      'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '6000')
    ))
  );
  v_result := public.post_supplier_bill_result(v_bill, 'lim-ok');
  IF v_result ->> 'outcome' <> 'posted' THEN RAISE EXCEPTION 'bill within limit failed: %', v_result; END IF;

  v_bill := public.create_supplier_bill(
    (SELECT company_a FROM p3),
    (SELECT id FROM public.suppliers WHERE supplier_code = 'SPOS' AND company_id = (SELECT company_a FROM p3)),
    'LIM-OVER', '2026-12-22', '2026-12-22', '2027-01-21',
    jsonb_build_array(jsonb_build_object(
      'description', 'Over limit', 'quantity', '1', 'unit_price', '20',
      'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '6000')
    ))
  );
  BEGIN
    PERFORM public.post_supplier_bill_result(v_bill, 'lim-over');
    RAISE EXCEPTION 'bill exceeding the credit limit should have failed';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'bill exceeding the credit limit should have failed' THEN RAISE; END IF;
    IF v_error <> 'supplier bill exceeds the supplier credit limit' THEN
      RAISE EXCEPTION 'over-limit bill failed for the wrong reason: %', v_error;
    END IF;
  END;

  PERFORM set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000004', false);
  BEGIN
    PERFORM public.post_supplier_bill_result(v_bill, 'lim-acct', true, 'accountant override');
    RAISE EXCEPTION 'accountant override should have failed';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'accountant override should have failed' THEN RAISE; END IF;
    IF v_error <> 'permission denied: ap.credit.override' THEN
      RAISE EXCEPTION 'accountant override failed for the wrong reason: %', v_error;
    END IF;
  END;
  PERFORM set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false);
  v_result := public.post_supplier_bill_result(v_bill, 'lim-owner', true, 'owner approved exposure');
  IF v_result ->> 'outcome' <> 'posted' THEN RAISE EXCEPTION 'authorized credit override failed: %', v_result; END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.audit_events
    WHERE action = 'ap.credit.override'
      AND entity_id = (SELECT id::text FROM public.suppliers WHERE supplier_code = 'SPOS' AND company_id = (SELECT company_a FROM p3))
  ) THEN
    RAISE EXCEPTION 'credit override was not audited';
  END IF;
END;
$$;

DO $$
DECLARE
  v_bill uuid;
  v_paid uuid;
  v_credit_bill uuid;
  v_result jsonb;
  v_error text;
  v_control numeric(20,4);
  v_net numeric(20,4);
BEGIN
  v_bill := public.create_supplier_bill(
    (SELECT company_a FROM p3),
    (SELECT id FROM public.suppliers WHERE supplier_code = 'S002' AND company_id = (SELECT company_a FROM p3)),
    'REV-1', '2026-12-22', '2026-12-22', '2027-01-21',
    jsonb_build_array(jsonb_build_object(
      'description', 'Reversible', 'quantity', '1', 'unit_price', '25',
      'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '6000')
    ))
  );
  PERFORM public.post_supplier_bill_result(v_bill, 'rev-bill');

  PERFORM set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000003', false);
  BEGIN
    PERFORM public.reverse_supplier_bill_result(v_bill, 'viewer', 'rev-viewer');
    RAISE EXCEPTION 'viewer reversal should have failed';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'viewer reversal should have failed' THEN RAISE; END IF;
    IF v_error <> 'permission denied: ap.bill.reverse' THEN
      RAISE EXCEPTION 'viewer reversal failed for the wrong reason: %', v_error;
    END IF;
  END;

  PERFORM set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000002', false);
  BEGIN
    v_result := public.reverse_supplier_bill_result(v_bill, 'cross company', 'rev-cross');
    IF v_result ->> 'outcome' NOT IN ('not_found', 'rejected') THEN
      RAISE EXCEPTION 'cross-company reversal should have failed';
    END IF;
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'cross-company reversal should have failed' THEN RAISE; END IF;
    IF v_error <> 'permission denied: ap.bill.reverse' THEN
      RAISE EXCEPTION 'cross-company reversal failed for the wrong reason: %', v_error;
    END IF;
  END;
  PERFORM set_config('request.jwt.claim.sub', 'a3000000-0000-0000-0000-000000000001', false);

  v_result := public.reverse_supplier_bill_result(v_bill, 'entered twice', 'rev-1');
  IF v_result ->> 'outcome' <> 'reversed' THEN RAISE EXCEPTION 'bill reversal failed: %', v_result; END IF;
  v_result := public.reverse_supplier_bill_result(v_bill, 'entered twice', 'rev-1');
  IF v_result ->> 'outcome' <> 'replayed' THEN RAISE EXCEPTION 'bill reversal retry failed: %', v_result; END IF;
  IF (SELECT status FROM public.supplier_bills WHERE id = v_bill) <> 'reversed' THEN
    RAISE EXCEPTION 'reversed bill status was not preserved';
  END IF;
  IF (SELECT journal_id FROM public.supplier_bills WHERE id = v_bill) IS NULL THEN
    RAISE EXCEPTION 'reversal removed the original journal';
  END IF;

  v_paid := public.create_supplier_bill(
    (SELECT company_a FROM p3),
    (SELECT id FROM public.suppliers WHERE supplier_code = 'S002' AND company_id = (SELECT company_a FROM p3)),
    'REV-PAY', '2026-12-22', '2026-12-22', '2027-01-21',
    jsonb_build_array(jsonb_build_object(
      'description', 'Paid bill', 'quantity', '1', 'unit_price', '16',
      'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '6000')
    ))
  );
  PERFORM public.post_supplier_bill_result(v_paid, 'rev-paid-bill');
  PERFORM public.create_supplier_payment(
    (SELECT company_a FROM p3),
    (SELECT id FROM public.suppliers WHERE supplier_code = 'S002' AND company_id = (SELECT company_a FROM p3)),
    '2026-12-22', 'bank_transfer', 16, 'MYR', 1
  );
  PERFORM public.post_supplier_payment_result(
    (SELECT id FROM public.supplier_payments WHERE supplier_id = (SELECT id FROM public.suppliers WHERE supplier_code = 'S002') AND amount = 16 AND status = 'draft'),
    'rev-pay'
  );
  PERFORM public.allocate_supplier_payment_result(
    (SELECT id FROM public.supplier_payments WHERE idempotency_key = 'rev-pay'),
    v_paid, 16, 'rev-alloc'
  );
  v_result := public.reverse_supplier_bill_result(v_paid, 'has payment', 'rev-paid');
  IF v_result ->> 'outcome' <> 'rejected' THEN RAISE EXCEPTION 'allocated bill reversal was not rejected: %', v_result; END IF;

  v_credit_bill := public.create_supplier_bill(
    (SELECT company_a FROM p3),
    (SELECT id FROM public.suppliers WHERE supplier_code = 'S002' AND company_id = (SELECT company_a FROM p3)),
    'REV-CN', '2026-12-22', '2026-12-22', '2027-01-21',
    jsonb_build_array(jsonb_build_object(
      'description', 'Credited bill', 'quantity', '1', 'unit_price', '18',
      'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '6000')
    ))
  );
  PERFORM public.post_supplier_bill_result(v_credit_bill, 'rev-cn-bill');
  PERFORM public.post_supplier_adjustment_result(
    public.create_supplier_adjustment(
      (SELECT company_a FROM p3),
      (SELECT id FROM public.suppliers WHERE supplier_code = 'S002' AND company_id = (SELECT company_a FROM p3)),
      'supplier_credit_note', '2026-12-22',
      jsonb_build_array(jsonb_build_object(
        'description', 'Linked', 'amount', '5',
        'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p3) AND code = '6000')
      )),
      v_credit_bill
    ),
    'rev-cn'
  );
  v_result := public.reverse_supplier_bill_result(v_credit_bill, 'has credit', 'rev-cn-bill-rev');
  IF v_result ->> 'outcome' <> 'rejected' THEN RAISE EXCEPTION 'credit-allocated bill reversal was not rejected: %', v_result; END IF;

  SELECT COALESCE(sum(net_ap_exposure), 0) INTO v_net FROM public.ap_aging((SELECT company_a FROM p3), '2026-12-31');
  v_control := public.ap_control_balance((SELECT company_a FROM p3), '2026-12-31');
  IF v_net <> v_control THEN
    RAISE EXCEPTION 'aging after bill reversal % does not reconcile to control %', v_net, v_control;
  END IF;
END;
$$;

SELECT public.lock_fiscal_period(id)
FROM public.fiscal_periods
WHERE company_id = (SELECT company_a FROM p3) AND starts_on = '2026-12-01';

DO $$
DECLARE
  v_error text;
  v_bill uuid := (SELECT id FROM public.supplier_bills WHERE supplier_invoice_number = 'LIM-NULL');
BEGIN
  BEGIN
    PERFORM public.reverse_supplier_bill_result(v_bill, 'period locked', 'rev-locked');
    RAISE EXCEPTION 'locked period reversal should have failed';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'locked period reversal should have failed' THEN RAISE; END IF;
    IF v_error <> 'cannot post into a locked or closed period' THEN
      RAISE EXCEPTION 'locked period reversal failed for the wrong reason: %', v_error;
    END IF;
  END;
  IF (SELECT status FROM public.supplier_bills WHERE id = v_bill) <> 'posted' THEN
    RAISE EXCEPTION 'locked period reversal changed the bill';
  END IF;
END;
$$;

SELECT public.unlock_fiscal_period(id)
FROM public.fiscal_periods
WHERE company_id = (SELECT company_a FROM p3) AND starts_on = '2026-12-01';

SELECT public.create_company('Phase Three C', '202001003003', 'C30000000003', 'HQ');
SELECT public.create_fiscal_year((SELECT id FROM public.companies WHERE legal_name = 'Phase Three C'), 2026);
INSERT INTO public.chart_of_accounts (company_id, code, name, account_type_code, normal_balance, is_postable)
SELECT c.id, v.code, v.name, v.typ, v.nb, true
FROM public.companies c
CROSS JOIN (VALUES
  ('2100','Accounts payable','payable','credit'),
  ('1400','Supplier advances','current_asset','debit'),
  ('1000','Bank','bank','debit'),
  ('3000','Opening equity','equity','credit'),
  ('6000','Purchases','operating_expense','debit')
) AS v(code, name, typ, nb)
WHERE c.legal_name = 'Phase Three C';
SELECT public.configure_ap_settings(
  (SELECT id FROM public.companies WHERE legal_name = 'Phase Three C'),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT id FROM public.companies WHERE legal_name = 'Phase Three C') AND code = '2100'),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT id FROM public.companies WHERE legal_name = 'Phase Three C') AND code = '1400'),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT id FROM public.companies WHERE legal_name = 'Phase Three C') AND code = '1000'),
  (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT id FROM public.companies WHERE legal_name = 'Phase Three C') AND code = '3000')
);
SELECT public.create_supplier((SELECT id FROM public.companies WHERE legal_name = 'Phase Three C'), 'SC1', 'Opening supplier');
SELECT public.create_supplier_bill(
  (SELECT id FROM public.companies WHERE legal_name = 'Phase Three C'),
  (SELECT id FROM public.suppliers WHERE supplier_code = 'SC1'),
  'OPEN-MISMATCH-BASE', '2026-04-01', '2026-04-01', '2026-04-30',
  jsonb_build_array(jsonb_build_object(
    'description', 'Existing AP', 'quantity', '1', 'unit_price', '10',
    'expense_account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT id FROM public.companies WHERE legal_name = 'Phase Three C') AND code = '6000')
  ))
);
SELECT public.post_supplier_bill_result(id, 'open-base')
FROM public.supplier_bills WHERE supplier_invoice_number = 'OPEN-MISMATCH-BASE';
SELECT public.import_supplier_opening_balances(
  (SELECT id FROM public.companies WHERE legal_name = 'Phase Three C'),
  (SELECT id FROM public.fiscal_years WHERE company_id = (SELECT id FROM public.companies WHERE legal_name = 'Phase Three C')),
  '2026-04-01',
  'mismatch',
  jsonb_build_array(jsonb_build_object(
    'supplier_id', (SELECT id FROM public.suppliers WHERE supplier_code = 'SC1'),
    'document_reference', 'OP-MISMATCH',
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
    (SELECT id FROM public.supplier_opening_batches WHERE source_reference = 'mismatch')
  );
  IF v_result ->> 'outcome' <> 'rejected' OR v_result ->> 'reason' <> 'supplier opening balances do not match the AP control account' THEN
    RAISE EXCEPTION 'opening mismatch was not rejected: %', v_result;
  END IF;
END;
$$;

RESET ROLE;

