-- Phase 2.1 fulfilment and credit-limit assertions.
-- Runs after Phase 2 assertions and migration 202612230012.

INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
  ('a2000000-0000-0000-0000-000000000004', 'ar-accountant@example.test', '{"full_name":"AR Accountant"}'),
  ('a2000000-0000-0000-0000-000000000005', 'ar-viewer@example.test', '{"full_name":"AR Viewer"}');

INSERT INTO public.memberships (company_id, user_id, role_code, status)
SELECT id, 'a2000000-0000-0000-0000-000000000004', 'accountant', 'active'
FROM public.companies WHERE legal_name = 'Phase Two A';
INSERT INTO public.memberships (company_id, user_id, role_code, status)
SELECT id, 'a2000000-0000-0000-0000-000000000005', 'viewer', 'active'
FROM public.companies WHERE legal_name = 'Phase Two A';

CREATE TEMP TABLE p2 AS
SELECT
  (SELECT id FROM public.companies WHERE legal_name = 'Phase Two A') AS company_a,
  (SELECT id FROM public.companies WHERE legal_name = 'Phase Two B') AS company_b;
GRANT SELECT ON p2 TO authenticated;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false);

DO $$
DECLARE
  v_limit numeric(20,4);
BEGIN
  SELECT credit_limit INTO v_limit
  FROM public.customer_credit_limits
  WHERE customer_id = (SELECT id FROM public.customers WHERE customer_code = 'C001' AND company_id = (SELECT company_a FROM p2));
  IF v_limit IS NOT NULL THEN
    RAISE EXCEPTION 'legacy zero credit limit was not converted to NULL, got %', v_limit;
  END IF;
END;
$$;

SELECT public.create_sales_order(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'C001' AND company_id = (SELECT company_a FROM p2)),
  '2026-12-23',
  '[{"description":"Fulfilment item","quantity":"10","unit_price":"5"}]'::jsonb
);

SELECT public.fulfil_sales_order(
  (SELECT id FROM public.sales_orders WHERE company_id = (SELECT company_a FROM p2) AND order_date = '2026-12-23' ORDER BY created_at DESC LIMIT 1),
  '2026-12-23',
  jsonb_build_array(jsonb_build_object(
    'order_line_id', (
      SELECT l.id FROM public.sales_order_lines l
      JOIN public.sales_orders o ON o.id = l.order_id
      WHERE o.company_id = (SELECT company_a FROM p2) AND o.order_date = '2026-12-23'
      ORDER BY o.created_at DESC LIMIT 1
    ),
    'quantity', '4'
  )),
  'fulfil-partial-1'
);

DO $$
DECLARE
  v_order uuid;
  v_line uuid;
  v_fulfilled numeric(20,4);
  v_status text;
  v_journals integer;
BEGIN
  SELECT o.id, l.id, l.fulfilled_quantity, o.fulfilment_status
    INTO v_order, v_line, v_fulfilled, v_status
  FROM public.sales_orders o
  JOIN public.sales_order_lines l ON l.order_id = o.id
  WHERE o.company_id = (SELECT company_a FROM p2) AND o.order_date = '2026-12-23'
  ORDER BY o.created_at DESC
  LIMIT 1;

  IF v_fulfilled <> 4.0000 OR v_status <> 'partial' THEN
    RAISE EXCEPTION 'partial fulfilment expected 4 and partial, got % %', v_fulfilled, v_status;
  END IF;

  PERFORM public.fulfil_sales_order(
    v_order, '2026-12-24',
    jsonb_build_array(jsonb_build_object('order_line_id', v_line, 'quantity', '6')),
    'fulfil-rest-1'
  );

  SELECT fulfilled_quantity INTO v_fulfilled FROM public.sales_order_lines WHERE id = v_line;
  SELECT fulfilment_status INTO v_status FROM public.sales_orders WHERE id = v_order;
  IF v_fulfilled <> 10.0000 OR v_status <> 'fulfilled' THEN
    RAISE EXCEPTION 'full fulfilment expected 10 and fulfilled, got % %', v_fulfilled, v_status;
  END IF;
  IF v_line IS NULL OR (SELECT quantity - fulfilled_quantity FROM public.sales_order_lines WHERE id = v_line) <> 0 THEN
    RAISE EXCEPTION 'remaining quantity expected 0';
  END IF;

  SELECT count(*) INTO v_journals
  FROM public.journal_entries
  WHERE company_id = (SELECT company_a FROM p2)
    AND description LIKE 'SF-%';
  IF v_journals <> 0 THEN
    RAISE EXCEPTION 'fulfilment created a journal';
  END IF;

  BEGIN
    PERFORM public.fulfil_sales_order(
      v_order, '2026-12-24',
      jsonb_build_array(jsonb_build_object('order_line_id', v_line, 'quantity', '1')),
      'fulfil-over-1'
    );
    RAISE EXCEPTION 'fulfilment of a fully fulfilled order should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'fulfilment of a fully fulfilled order should have failed' THEN RAISE; END IF;
  END;

  PERFORM public.fulfil_sales_order(
    v_order, '2026-12-24',
    jsonb_build_array(jsonb_build_object('order_line_id', v_line, 'quantity', '6')),
    'fulfil-rest-1'
  );
  SELECT fulfilled_quantity INTO v_fulfilled FROM public.sales_order_lines WHERE id = v_line;
  IF v_fulfilled <> 10.0000 THEN
    RAISE EXCEPTION 'duplicate fulfilment request changed the fulfilled quantity';
  END IF;
END;
$$;

SELECT public.create_sales_order(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'C001' AND company_id = (SELECT company_a FROM p2)),
  '2026-12-25',
  '[{"description":"Limit item","quantity":"5","unit_price":"5"}]'::jsonb
);

DO $$
DECLARE
  v_order uuid;
  v_line uuid;
BEGIN
  SELECT o.id, l.id INTO v_order, v_line
  FROM public.sales_orders o
  JOIN public.sales_order_lines l ON l.order_id = o.id
  WHERE o.company_id = (SELECT company_a FROM p2) AND o.order_date = '2026-12-25';

  BEGIN
    PERFORM public.fulfil_sales_order(v_order, '2026-12-25', jsonb_build_array(jsonb_build_object('order_line_id', v_line, 'quantity', '0')), NULL);
    RAISE EXCEPTION 'zero fulfilment should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'zero fulfilment should have failed' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM public.fulfil_sales_order(v_order, '2026-12-25', jsonb_build_array(jsonb_build_object('order_line_id', v_line, 'quantity', '-1')), NULL);
    RAISE EXCEPTION 'negative fulfilment should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'negative fulfilment should have failed' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM public.fulfil_sales_order(v_order, '2026-12-25', jsonb_build_array(jsonb_build_object('order_line_id', v_line, 'quantity', '6')), NULL);
    RAISE EXCEPTION 'fulfilment above ordered quantity should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'fulfilment above ordered quantity should have failed' THEN RAISE; END IF;
  END;

  PERFORM public.fulfil_sales_order(v_order, '2026-12-25', jsonb_build_array(jsonb_build_object('order_line_id', v_line, 'quantity', '2')), NULL);
END;
$$;

DO $$
DECLARE
  v_order uuid;
  v_line uuid;
BEGIN
  SELECT o.id, l.id INTO v_order, v_line
  FROM public.sales_orders o
  JOIN public.sales_order_lines l ON l.order_id = o.id
  WHERE o.company_id = (SELECT company_a FROM p2) AND o.order_date = '2026-12-25';

  BEGIN
    PERFORM public.fulfil_sales_order(v_order, '2026-12-25', jsonb_build_array(jsonb_build_object('order_line_id', v_line, 'quantity', '4')), NULL);
    RAISE EXCEPTION 'fulfilment above remaining quantity should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'fulfilment above remaining quantity should have failed' THEN RAISE; END IF;
  END;

  BEGIN
    PERFORM public.cancel_sales_order(v_order);
    RAISE EXCEPTION 'cancelling a partially fulfilled order should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'cancelling a partially fulfilled order should have failed' THEN RAISE; END IF;
  END;
END;
$$;

SELECT public.create_sales_order(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'C001' AND company_id = (SELECT company_a FROM p2)),
  '2026-12-26',
  '[{"description":"Cancel item","quantity":"1","unit_price":"5"}]'::jsonb
);
SELECT public.cancel_sales_order(id)
FROM public.sales_orders
WHERE company_id = (SELECT company_a FROM p2) AND order_date = '2026-12-26';

DO $$
BEGIN
  BEGIN
    PERFORM public.fulfil_sales_order(
      (SELECT id FROM public.sales_orders WHERE company_id = (SELECT company_a FROM p2) AND order_date = '2026-12-26'),
      '2026-12-26',
      jsonb_build_array(jsonb_build_object(
        'order_line_id', (
          SELECT l.id FROM public.sales_order_lines l
          JOIN public.sales_orders o ON o.id = l.order_id
          WHERE o.order_date = '2026-12-26' AND o.company_id = (SELECT company_a FROM p2)
        ),
        'quantity', '1'
      )),
      NULL
    );
    RAISE EXCEPTION 'fulfilment of a cancelled order should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'fulfilment of a cancelled order should have failed' THEN RAISE; END IF;
  END;

  BEGIN
    PERFORM public.fulfil_sales_order(
      '00000000-0000-4000-8000-000000000099',
      '2026-12-26',
      '[{"order_line_id":"00000000-0000-4000-8000-000000000098","quantity":"1"}]'::jsonb,
      NULL
    );
    RAISE EXCEPTION 'fulfilment of a missing order should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'fulfilment of a missing order should have failed' THEN RAISE; END IF;
  END;
END;
$$;

SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000005', false);
DO $$
BEGIN
  BEGIN
    PERFORM public.fulfil_sales_order(
      (SELECT id FROM public.sales_orders WHERE company_id = (SELECT company_a FROM p2) AND order_date = '2026-12-25'),
      '2026-12-25',
      jsonb_build_array(jsonb_build_object(
        'order_line_id', (
          SELECT l.id FROM public.sales_order_lines l
          JOIN public.sales_orders o ON o.id = l.order_id
          WHERE o.order_date = '2026-12-25'
        ),
        'quantity', '1'
      )),
      NULL
    );
    RAISE EXCEPTION 'unauthorized fulfilment should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'unauthorized fulfilment should have failed' THEN RAISE; END IF;
  END;
END;
$$;

SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000003', false);
DO $$
BEGIN
  BEGIN
    PERFORM public.fulfil_sales_order(
      (SELECT id FROM public.sales_orders WHERE order_date = '2026-12-25' LIMIT 1),
      '2026-12-25',
      '[{"order_line_id":"00000000-0000-4000-8000-000000000097","quantity":"1"}]'::jsonb,
      NULL
    );
    RAISE EXCEPTION 'cross-company fulfilment should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'cross-company fulfilment should have failed' THEN RAISE; END IF;
  END;
END;
$$;

SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false);

SELECT public.create_customer(
  (SELECT company_a FROM p2), 'CNULL', 'No limit', 'business', 'local', NULL, 'MYR',
  NULL, NULL, NULL, NULL, NULL, NULL, NULL
);
SELECT public.create_customer(
  (SELECT company_a FROM p2), 'CZERO', 'Zero limit', 'business', 'local', NULL, 'MYR',
  NULL, NULL, NULL, NULL, NULL, NULL, 0
);
SELECT public.create_customer(
  (SELECT company_a FROM p2), 'CPOS', 'Positive limit', 'business', 'local', NULL, 'MYR',
  NULL, NULL, NULL, NULL, NULL, NULL, 100
);

SELECT public.create_sales_invoice(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'CNULL' AND company_id = (SELECT company_a FROM p2)),
  '2026-12-23', '2027-01-22', 'MYR', 1, 'exclusive', 0,
  '[{"description":"Unlimited","quantity":"1","unit_price":"250"}]'::jsonb
);
SELECT public.post_sales_invoice(id)
FROM public.sales_invoices
WHERE customer_id = (SELECT id FROM public.customers WHERE customer_code = 'CNULL' AND company_id = (SELECT company_a FROM p2))
  AND status = 'draft';

SELECT public.create_sales_invoice(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'CZERO' AND company_id = (SELECT company_a FROM p2)),
  '2026-12-23', '2027-01-22', 'MYR', 1, 'exclusive', 0,
  '[{"description":"Blocked","quantity":"1","unit_price":"10"}]'::jsonb
);

DO $$
BEGIN
  BEGIN
    PERFORM public.post_sales_invoice(id)
    FROM public.sales_invoices
    WHERE customer_id = (SELECT id FROM public.customers WHERE customer_code = 'CZERO' AND company_id = (SELECT company_a FROM p2))
      AND status = 'draft';
    RAISE EXCEPTION 'zero credit limit should have blocked posting';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'zero credit limit should have blocked posting' THEN RAISE; END IF;
  END;
END;
$$;

SELECT public.create_sales_invoice(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'CPOS' AND company_id = (SELECT company_a FROM p2)),
  '2026-12-23', '2027-01-22', 'MYR', 1, 'exclusive', 0,
  '[{"description":"At limit","quantity":"1","unit_price":"100"}]'::jsonb
);
SELECT public.post_sales_invoice(id)
FROM public.sales_invoices
WHERE customer_id = (SELECT id FROM public.customers WHERE customer_code = 'CPOS' AND company_id = (SELECT company_a FROM p2))
  AND status = 'draft';

SELECT public.create_sales_invoice(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'CPOS' AND company_id = (SELECT company_a FROM p2)),
  '2026-12-23', '2027-01-22', 'MYR', 1, 'exclusive', 0,
  '[{"description":"Over limit","quantity":"1","unit_price":"1"}]'::jsonb
);

DO $$
DECLARE
  v_invoice uuid;
BEGIN
  SELECT id INTO v_invoice
  FROM public.sales_invoices
  WHERE customer_id = (SELECT id FROM public.customers WHERE customer_code = 'CPOS' AND company_id = (SELECT company_a FROM p2))
    AND status = 'draft';
  BEGIN
    PERFORM public.post_sales_invoice(v_invoice);
    RAISE EXCEPTION 'amount above the credit limit should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'amount above the credit limit should have failed' THEN RAISE; END IF;
  END;
END;
$$;

SELECT public.create_customer_receipt(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'CPOS' AND company_id = (SELECT company_a FROM p2)),
  '2026-12-23', 'bank', 40, 'MYR', 1
);
SELECT public.post_customer_receipt(id)
FROM public.customer_receipts
WHERE customer_id = (SELECT id FROM public.customers WHERE customer_code = 'CPOS' AND company_id = (SELECT company_a FROM p2))
  AND status = 'draft';
SELECT public.allocate_customer_receipt(
  (SELECT id FROM public.customer_receipts WHERE customer_id = (SELECT id FROM public.customers WHERE customer_code = 'CPOS' AND company_id = (SELECT company_a FROM p2)) AND status = 'posted'),
  (SELECT id FROM public.sales_invoices WHERE customer_id = (SELECT id FROM public.customers WHERE customer_code = 'CPOS' AND company_id = (SELECT company_a FROM p2)) AND status = 'posted'),
  40
);

SELECT public.post_sales_invoice(id)
FROM public.sales_invoices
WHERE customer_id = (SELECT id FROM public.customers WHERE customer_code = 'CPOS' AND company_id = (SELECT company_a FROM p2))
  AND status = 'draft';

SELECT public.create_customer_receipt(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'CZERO' AND company_id = (SELECT company_a FROM p2)),
  '2026-12-23', 'bank', 10, 'MYR', 1
);
SELECT public.post_customer_receipt(id)
FROM public.customer_receipts
WHERE customer_id = (SELECT id FROM public.customers WHERE customer_code = 'CZERO' AND company_id = (SELECT company_a FROM p2))
  AND status = 'draft';
SELECT public.post_sales_invoice(id)
FROM public.sales_invoices
WHERE customer_id = (SELECT id FROM public.customers WHERE customer_code = 'CZERO' AND company_id = (SELECT company_a FROM p2))
  AND status = 'draft';

SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000004', false);
SELECT public.create_sales_invoice(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'CZERO' AND company_id = (SELECT company_a FROM p2)),
  '2026-12-24', '2027-01-23', 'MYR', 1, 'exclusive', 0,
  '[{"description":"Override blocked","quantity":"1","unit_price":"5"}]'::jsonb
);
DO $$
BEGIN
  BEGIN
    PERFORM public.post_sales_invoice(
      (SELECT id FROM public.sales_invoices WHERE invoice_date = '2026-12-24' AND status = 'draft' AND customer_id = (SELECT id FROM public.customers WHERE customer_code = 'CZERO' AND company_id = (SELECT company_a FROM p2))),
      true,
      'accountant override'
    );
    RAISE EXCEPTION 'unauthorized credit override should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'unauthorized credit override should have failed' THEN RAISE; END IF;
  END;
END;
$$;

SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false);
SELECT public.post_sales_invoice(
  (SELECT id FROM public.sales_invoices WHERE invoice_date = '2026-12-24' AND status = 'draft' AND customer_id = (SELECT id FROM public.customers WHERE customer_code = 'CZERO' AND company_id = (SELECT company_a FROM p2))),
  true,
  'owner approved temporary excess'
);

DO $$
DECLARE
  v_audit integer;
BEGIN
  SELECT count(*) INTO v_audit FROM public.audit_events WHERE action = 'credit.override';
  IF v_audit < 1 THEN
    RAISE EXCEPTION 'authorized credit override was not audited';
  END IF;
END;
$$;

RESET ROLE;
