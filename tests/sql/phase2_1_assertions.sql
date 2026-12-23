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
  IF NOT EXISTS (
    SELECT 1
    FROM public.customer_credit_limit_conversions
    WHERE customer_id = (SELECT id FROM public.customers WHERE customer_code = 'C001' AND company_id = (SELECT company_a FROM p2))
      AND original_credit_limit = 0
      AND converted_credit_limit IS NULL
  ) THEN
    RAISE EXCEPTION 'legacy zero credit limit conversion was not recorded';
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
    IF SQLERRM <> 'sales order is already fully fulfilled' THEN
      RAISE EXCEPTION 'fully fulfilled order failed for the wrong reason: %', SQLERRM;
    END IF;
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
    IF SQLERRM <> 'fulfilled quantity must be greater than zero' THEN
      RAISE EXCEPTION 'zero fulfilment failed for the wrong reason: %', SQLERRM;
    END IF;
  END;
  BEGIN
    PERFORM public.fulfil_sales_order(v_order, '2026-12-25', jsonb_build_array(jsonb_build_object('order_line_id', v_line, 'quantity', '-1')), NULL);
    RAISE EXCEPTION 'negative fulfilment should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'negative fulfilment should have failed' THEN RAISE; END IF;
    IF SQLERRM <> 'fulfilled quantity must be greater than zero' THEN
      RAISE EXCEPTION 'negative fulfilment failed for the wrong reason: %', SQLERRM;
    END IF;
  END;
  BEGIN
    PERFORM public.fulfil_sales_order(v_order, '2026-12-25', jsonb_build_array(jsonb_build_object('order_line_id', v_line, 'quantity', '6')), NULL);
    RAISE EXCEPTION 'fulfilment above ordered quantity should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'fulfilment above ordered quantity should have failed' THEN RAISE; END IF;
    IF SQLERRM <> 'fulfilment exceeds the ordered quantity' THEN
      RAISE EXCEPTION 'over-order fulfilment failed for the wrong reason: %', SQLERRM;
    END IF;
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
    IF SQLERRM <> 'fulfilment exceeds the remaining quantity' THEN
      RAISE EXCEPTION 'over-remaining fulfilment failed for the wrong reason: %', SQLERRM;
    END IF;
  END;

  BEGIN
    PERFORM public.cancel_sales_order(v_order);
    RAISE EXCEPTION 'cancelling a partially fulfilled order should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'cancelling a partially fulfilled order should have failed' THEN RAISE; END IF;
    IF SQLERRM <> 'a fulfilled or invoiced sales order cannot be cancelled' THEN
      RAISE EXCEPTION 'partial fulfilment cancel failed for the wrong reason: %', SQLERRM;
    END IF;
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
    IF SQLERRM <> 'sales order is not open' THEN
      RAISE EXCEPTION 'cancelled order fulfilment failed for the wrong reason: %', SQLERRM;
    END IF;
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
    IF SQLERRM <> 'sales order not found' THEN
      RAISE EXCEPTION 'missing order fulfilment failed for the wrong reason: %', SQLERRM;
    END IF;
  END;
END;
$$;

CREATE TEMP TABLE fulfil_guard AS
SELECT
  o.id AS order_id,
  l.id AS line_id,
  l.fulfilled_quantity,
  (SELECT count(*) FROM public.sales_order_fulfilments f WHERE f.order_id = o.id) AS fulfilment_count
FROM public.sales_orders o
JOIN public.sales_order_lines l ON l.order_id = o.id
WHERE o.company_id = (SELECT company_a FROM p2) AND o.order_date = '2026-12-25';
GRANT SELECT ON fulfil_guard TO authenticated;

SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000005', false);
DO $$
DECLARE
  v_error text;
BEGIN
  BEGIN
    PERFORM public.fulfil_sales_order(
      (SELECT order_id FROM fulfil_guard),
      '2026-12-25',
      jsonb_build_array(jsonb_build_object(
        'order_line_id', (SELECT line_id FROM fulfil_guard),
        'quantity', '1'
      )),
      NULL
    );
    RAISE EXCEPTION 'unauthorized fulfilment should have failed';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'unauthorized fulfilment should have failed' THEN RAISE; END IF;
    IF v_error <> 'permission denied: ar.order.create' THEN
      RAISE EXCEPTION 'unauthorized fulfilment failed for the wrong reason: %', v_error;
    END IF;
  END;
END;
$$;

SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false);
DO $$
BEGIN
  IF (SELECT fulfilled_quantity FROM public.sales_order_lines WHERE id = (SELECT line_id FROM fulfil_guard))
     <> (SELECT fulfilled_quantity FROM fulfil_guard) THEN
    RAISE EXCEPTION 'unauthorized fulfilment changed the fulfilled quantity';
  END IF;
  IF (SELECT count(*) FROM public.sales_order_fulfilments WHERE order_id = (SELECT order_id FROM fulfil_guard))
     <> (SELECT fulfilment_count FROM fulfil_guard) THEN
    RAISE EXCEPTION 'unauthorized fulfilment created a fulfilment record';
  END IF;
END;
$$;

SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000003', false);
DO $$
DECLARE
  v_error text;
BEGIN
  BEGIN
    PERFORM public.fulfil_sales_order(
      (SELECT order_id FROM fulfil_guard),
      '2026-12-25',
      jsonb_build_array(jsonb_build_object(
        'order_line_id', (SELECT line_id FROM fulfil_guard),
        'quantity', '1'
      )),
      NULL
    );
    RAISE EXCEPTION 'cross-company fulfilment should have failed';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'cross-company fulfilment should have failed' THEN RAISE; END IF;
    IF v_error <> 'permission denied: ar.order.create' THEN
      RAISE EXCEPTION 'cross-company fulfilment failed for the wrong reason: %', v_error;
    END IF;
  END;

  IF EXISTS (
    SELECT 1 FROM public.sales_order_fulfilments
    WHERE order_id = (SELECT order_id FROM fulfil_guard)
  ) THEN
    RAISE EXCEPTION 'Phase Two B can read a Phase Two A fulfilment';
  END IF;
END;
$$;

SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false);
DO $$
BEGIN
  IF (SELECT fulfilled_quantity FROM public.sales_order_lines WHERE id = (SELECT line_id FROM fulfil_guard))
     <> (SELECT fulfilled_quantity FROM fulfil_guard) THEN
    RAISE EXCEPTION 'cross-company fulfilment changed Phase Two A quantity';
  END IF;
  IF (SELECT count(*) FROM public.sales_order_fulfilments WHERE order_id = (SELECT order_id FROM fulfil_guard))
     <> (SELECT fulfilment_count FROM fulfil_guard) THEN
    RAISE EXCEPTION 'cross-company fulfilment created a Phase Two A fulfilment';
  END IF;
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
    IF SQLERRM <> 'invoice exceeds the customer credit limit' THEN
      RAISE EXCEPTION 'zero credit limit failed for the wrong reason: %', SQLERRM;
    END IF;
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
    IF SQLERRM <> 'invoice exceeds the customer credit limit' THEN
      RAISE EXCEPTION 'credit limit breach failed for the wrong reason: %', SQLERRM;
    END IF;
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
    IF SQLERRM <> 'permission denied: ar.credit.override' THEN
      RAISE EXCEPTION 'unauthorized credit override failed for the wrong reason: %', SQLERRM;
    END IF;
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

-- Idempotent fulfilment must match the original order, lines, and quantities.
SELECT public.create_sales_order(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'C001' AND company_id = (SELECT company_a FROM p2)),
  '2027-01-02',
  '[{"description":"Idempotent A","quantity":"8","unit_price":"5"},{"description":"Idempotent B","quantity":"8","unit_price":"5"}]'::jsonb
);
SELECT public.create_sales_order(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'C001' AND company_id = (SELECT company_a FROM p2)),
  '2027-01-03',
  '[{"description":"Other order","quantity":"4","unit_price":"5"}]'::jsonb
);

DO $$
DECLARE
  v_order uuid;
  v_line_a uuid;
  v_line_b uuid;
  v_other_order uuid;
  v_other_line uuid;
  v_first uuid;
  v_again uuid;
  v_second uuid;
  v_error text;
  v_count integer;
BEGIN
  SELECT o.id INTO v_order
  FROM public.sales_orders o
  WHERE o.company_id = (SELECT company_a FROM p2) AND o.order_date = '2027-01-02';
  SELECT id INTO v_line_a FROM public.sales_order_lines WHERE order_id = v_order AND description = 'Idempotent A';
  SELECT id INTO v_line_b FROM public.sales_order_lines WHERE order_id = v_order AND description = 'Idempotent B';
  SELECT o.id, l.id INTO v_other_order, v_other_line
  FROM public.sales_orders o
  JOIN public.sales_order_lines l ON l.order_id = o.id
  WHERE o.company_id = (SELECT company_a FROM p2) AND o.order_date = '2027-01-03';

  v_first := public.fulfil_sales_order(
    v_order, '2027-01-02',
    jsonb_build_array(
      jsonb_build_object('order_line_id', v_line_b, 'quantity', '2'),
      jsonb_build_object('order_line_id', v_line_a, 'quantity', '1')
    ),
    'idem-same-1'
  );
  v_again := public.fulfil_sales_order(
    v_order, '2027-01-02',
    jsonb_build_array(
      jsonb_build_object('order_line_id', v_line_a, 'quantity', '1.0000'),
      jsonb_build_object('order_line_id', v_line_b, 'quantity', '2')
    ),
    'idem-same-1'
  );
  IF v_again <> v_first THEN
    RAISE EXCEPTION 'same idempotency key and payload did not return the original fulfilment';
  END IF;
  IF (SELECT fulfilled_quantity FROM public.sales_order_lines WHERE id = v_line_a) <> 1
     OR (SELECT fulfilled_quantity FROM public.sales_order_lines WHERE id = v_line_b) <> 2 THEN
    RAISE EXCEPTION 'idempotent retry changed fulfilled quantities';
  END IF;

  BEGIN
    PERFORM public.fulfil_sales_order(
      v_order, '2027-01-02',
      jsonb_build_array(
        jsonb_build_object('order_line_id', v_line_a, 'quantity', '3'),
        jsonb_build_object('order_line_id', v_line_b, 'quantity', '2')
      ),
      'idem-same-1'
    );
    RAISE EXCEPTION 'changed fulfilment quantity should have failed';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'changed fulfilment quantity should have failed' THEN RAISE; END IF;
    IF v_error <> 'fulfilment idempotency conflict' THEN
      RAISE EXCEPTION 'changed quantity failed for the wrong reason: %', v_error;
    END IF;
  END;

  BEGIN
    PERFORM public.fulfil_sales_order(
      v_order, '2027-01-02',
      jsonb_build_array(jsonb_build_object('order_line_id', v_line_a, 'quantity', '1')),
      'idem-same-1'
    );
    RAISE EXCEPTION 'changed fulfilment line should have failed';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'changed fulfilment line should have failed' THEN RAISE; END IF;
    IF v_error <> 'fulfilment idempotency conflict' THEN
      RAISE EXCEPTION 'changed line failed for the wrong reason: %', v_error;
    END IF;
  END;

  BEGIN
    PERFORM public.fulfil_sales_order(
      v_other_order, '2027-01-03',
      jsonb_build_array(jsonb_build_object('order_line_id', v_other_line, 'quantity', '1')),
      'idem-same-1'
    );
    RAISE EXCEPTION 'changed fulfilment order should have failed';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'changed fulfilment order should have failed' THEN RAISE; END IF;
    IF v_error <> 'fulfilment idempotency conflict' THEN
      RAISE EXCEPTION 'changed order failed for the wrong reason: %', v_error;
    END IF;
  END;

  v_second := public.fulfil_sales_order(
    v_order, '2027-01-02',
    jsonb_build_array(jsonb_build_object('order_line_id', v_line_a, 'quantity', '1')),
    'idem-other-1'
  );
  IF v_second = v_first THEN
    RAISE EXCEPTION 'different idempotency keys returned the same fulfilment';
  END IF;
  SELECT count(*) INTO v_count FROM public.sales_order_fulfilments WHERE order_id = v_order;
  IF v_count <> 2 THEN
    RAISE EXCEPTION 'expected two fulfilments after distinct keys, got %', v_count;
  END IF;
  IF (SELECT request_hash FROM public.sales_order_fulfilments WHERE id = v_first) IS NULL THEN
    RAISE EXCEPTION 'fulfilment request hash was not stored';
  END IF;
END;
$$;

-- Credit position distinguishes receivables, advances, allocations, and exposure.
SELECT public.create_customer(
  (SELECT company_a FROM p2), 'CZSHORT', 'Short advance', 'business', 'local', NULL, 'MYR',
  NULL, NULL, NULL, NULL, NULL, NULL, 0
);
SELECT public.create_customer(
  (SELECT company_a FROM p2), 'CZALLOC', 'Allocated advance', 'business', 'local', NULL, 'MYR',
  NULL, NULL, NULL, NULL, NULL, NULL, 0
);
SELECT public.create_customer(
  (SELECT company_a FROM p2), 'CPART', 'Partial payment', 'business', 'local', NULL, 'MYR',
  NULL, NULL, NULL, NULL, NULL, NULL, 100
);

SELECT public.create_customer_receipt(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'CZSHORT' AND company_id = (SELECT company_a FROM p2)),
  '2027-01-04', 'bank', 4, 'MYR', 1
);
SELECT public.post_customer_receipt(id)
FROM public.customer_receipts
WHERE customer_id = (SELECT id FROM public.customers WHERE customer_code = 'CZSHORT' AND company_id = (SELECT company_a FROM p2));
SELECT public.create_sales_invoice(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'CZSHORT' AND company_id = (SELECT company_a FROM p2)),
  '2027-01-04', '2027-02-03', 'MYR', 1, 'exclusive', 0,
  '[{"description":"Short advance sale","quantity":"1","unit_price":"10"}]'::jsonb
);

DO $$
DECLARE
  v_error text;
  v_invoice uuid;
  v_position jsonb;
BEGIN
  SELECT id INTO v_invoice FROM public.sales_invoices
  WHERE customer_id = (SELECT id FROM public.customers WHERE customer_code = 'CZSHORT' AND company_id = (SELECT company_a FROM p2));
  v_position := public.ar_credit_position(
    (SELECT id FROM public.customers WHERE customer_code = 'CZSHORT' AND company_id = (SELECT company_a FROM p2))
  );
  IF (v_position ->> 'available_prepaid_funds')::numeric <> 4
     OR (v_position ->> 'outstanding_receivables')::numeric <> 0
     OR (v_position ->> 'credit_exposure')::numeric <> -4 THEN
    RAISE EXCEPTION 'short advance position was unexpected: %', v_position;
  END IF;
  BEGIN
    PERFORM public.post_sales_invoice(v_invoice);
    RAISE EXCEPTION 'insufficient advance should have blocked posting';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'insufficient advance should have blocked posting' THEN RAISE; END IF;
    IF v_error <> 'invoice exceeds the customer credit limit' THEN
      RAISE EXCEPTION 'insufficient advance failed for the wrong reason: %', v_error;
    END IF;
  END;
  IF (SELECT status FROM public.sales_invoices WHERE id = v_invoice) <> 'draft' THEN
    RAISE EXCEPTION 'blocked invoice was posted';
  END IF;
  IF (SELECT unallocated_amount FROM public.customer_receipts
      WHERE customer_id = (SELECT id FROM public.customers WHERE customer_code = 'CZSHORT' AND company_id = (SELECT company_a FROM p2))) <> 4 THEN
    RAISE EXCEPTION 'blocked posting changed the unallocated advance';
  END IF;
END;
$$;

SELECT public.create_customer_receipt(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'CZALLOC' AND company_id = (SELECT company_a FROM p2)),
  '2027-01-04', 'bank', 20, 'MYR', 1
);
SELECT public.post_customer_receipt(id)
FROM public.customer_receipts
WHERE customer_id = (SELECT id FROM public.customers WHERE customer_code = 'CZALLOC' AND company_id = (SELECT company_a FROM p2));
SELECT public.create_sales_invoice(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'CZALLOC' AND company_id = (SELECT company_a FROM p2)),
  '2027-01-04', '2027-02-03', 'MYR', 1, 'exclusive', 0,
  '[{"description":"Prepaid sale","quantity":"1","unit_price":"20"}]'::jsonb
);
SELECT public.post_sales_invoice(id)
FROM public.sales_invoices
WHERE customer_id = (SELECT id FROM public.customers WHERE customer_code = 'CZALLOC' AND company_id = (SELECT company_a FROM p2))
  AND status = 'draft';

DO $$
DECLARE
  v_invoice uuid;
  v_position jsonb;
BEGIN
  SELECT id INTO v_invoice FROM public.sales_invoices
  WHERE customer_id = (SELECT id FROM public.customers WHERE customer_code = 'CZALLOC' AND company_id = (SELECT company_a FROM p2))
    AND status = 'posted';
  IF (SELECT outstanding_amount FROM public.sales_invoices WHERE id = v_invoice) <> 20 THEN
    RAISE EXCEPTION 'unallocated advance was treated as invoice payment';
  END IF;
  v_position := public.ar_credit_position(
    (SELECT id FROM public.customers WHERE customer_code = 'CZALLOC' AND company_id = (SELECT company_a FROM p2))
  );
  IF (v_position ->> 'outstanding_receivables')::numeric <> 20
     OR (v_position ->> 'unallocated_advances')::numeric <> 20
     OR (v_position ->> 'allocated_receipts')::numeric <> 0
     OR (v_position ->> 'credit_exposure')::numeric <> 0 THEN
    RAISE EXCEPTION 'prepaid sale position was unexpected: %', v_position;
  END IF;
END;
$$;

SELECT public.allocate_customer_receipt(
  (SELECT id FROM public.customer_receipts WHERE customer_id = (SELECT id FROM public.customers WHERE customer_code = 'CZALLOC' AND company_id = (SELECT company_a FROM p2)) AND status = 'posted'),
  (SELECT id FROM public.sales_invoices WHERE customer_id = (SELECT id FROM public.customers WHERE customer_code = 'CZALLOC' AND company_id = (SELECT company_a FROM p2)) AND status = 'posted'),
  20
);
SELECT public.create_sales_invoice(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'CZALLOC' AND company_id = (SELECT company_a FROM p2)),
  '2027-01-05', '2027-02-04', 'MYR', 1, 'exclusive', 0,
  '[{"description":"After allocation","quantity":"1","unit_price":"5"}]'::jsonb
);

DO $$
DECLARE
  v_error text;
  v_position jsonb;
BEGIN
  v_position := public.ar_credit_position(
    (SELECT id FROM public.customers WHERE customer_code = 'CZALLOC' AND company_id = (SELECT company_a FROM p2))
  );
  IF (v_position ->> 'outstanding_receivables')::numeric <> 0
     OR (v_position ->> 'unallocated_advances')::numeric <> 0
     OR (v_position ->> 'allocated_receipts')::numeric <> 20
     OR (v_position ->> 'credit_exposure')::numeric <> 0 THEN
    RAISE EXCEPTION 'allocated receipt position was unexpected: %', v_position;
  END IF;
  BEGIN
    PERFORM public.post_sales_invoice(id)
    FROM public.sales_invoices
    WHERE customer_id = (SELECT id FROM public.customers WHERE customer_code = 'CZALLOC' AND company_id = (SELECT company_a FROM p2))
      AND status = 'draft';
    RAISE EXCEPTION 'allocated receipt should not fund a later credit sale';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'allocated receipt should not fund a later credit sale' THEN RAISE; END IF;
    IF v_error <> 'invoice exceeds the customer credit limit' THEN
      RAISE EXCEPTION 'allocated receipt failed for the wrong reason: %', v_error;
    END IF;
  END;
END;
$$;

SELECT public.create_sales_invoice(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'CPART' AND company_id = (SELECT company_a FROM p2)),
  '2027-01-04', '2027-02-03', 'MYR', 1, 'exclusive', 0,
  '[{"description":"Partial","quantity":"1","unit_price":"100"}]'::jsonb
);
SELECT public.post_sales_invoice(id)
FROM public.sales_invoices
WHERE customer_id = (SELECT id FROM public.customers WHERE customer_code = 'CPART' AND company_id = (SELECT company_a FROM p2))
  AND status = 'draft';
SELECT public.create_customer_receipt(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'CPART' AND company_id = (SELECT company_a FROM p2)),
  '2027-01-04', 'bank', 40, 'MYR', 1
);
SELECT public.post_customer_receipt(id)
FROM public.customer_receipts
WHERE customer_id = (SELECT id FROM public.customers WHERE customer_code = 'CPART' AND company_id = (SELECT company_a FROM p2));
SELECT public.allocate_customer_receipt(
  (SELECT id FROM public.customer_receipts WHERE customer_id = (SELECT id FROM public.customers WHERE customer_code = 'CPART' AND company_id = (SELECT company_a FROM p2))),
  (SELECT id FROM public.sales_invoices WHERE customer_id = (SELECT id FROM public.customers WHERE customer_code = 'CPART' AND company_id = (SELECT company_a FROM p2)) AND status = 'posted'),
  40
);
SELECT public.create_sales_invoice(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'CPART' AND company_id = (SELECT company_a FROM p2)),
  '2027-01-05', '2027-02-04', 'MYR', 1, 'exclusive', 0,
  '[{"description":"Uses remaining credit","quantity":"1","unit_price":"40"}]'::jsonb
);
SELECT public.post_sales_invoice(id)
FROM public.sales_invoices
WHERE customer_id = (SELECT id FROM public.customers WHERE customer_code = 'CPART' AND company_id = (SELECT company_a FROM p2))
  AND invoice_date = '2027-01-05';
SELECT public.create_sales_invoice(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'CPART' AND company_id = (SELECT company_a FROM p2)),
  '2027-01-06', '2027-02-05', 'MYR', 1, 'exclusive', 0,
  '[{"description":"Above remaining credit","quantity":"1","unit_price":"1"}]'::jsonb
);

DO $$
DECLARE
  v_error text;
  v_position jsonb;
BEGIN
  v_position := public.ar_credit_position(
    (SELECT id FROM public.customers WHERE customer_code = 'CPART' AND company_id = (SELECT company_a FROM p2))
  );
  IF (v_position ->> 'outstanding_receivables')::numeric <> 100
     OR (v_position ->> 'allocated_receipts')::numeric <> 40
     OR (v_position ->> 'credit_exposure')::numeric <> 100
     OR (v_position ->> 'remaining_credit')::numeric <> 0 THEN
    RAISE EXCEPTION 'partial payment position was unexpected: %', v_position;
  END IF;
  BEGIN
    PERFORM public.post_sales_invoice(id)
    FROM public.sales_invoices
    WHERE customer_id = (SELECT id FROM public.customers WHERE customer_code = 'CPART' AND company_id = (SELECT company_a FROM p2))
      AND invoice_date = '2027-01-06';
    RAISE EXCEPTION 'amount above remaining credit should have failed';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'amount above remaining credit should have failed' THEN RAISE; END IF;
    IF v_error <> 'invoice exceeds the customer credit limit' THEN
      RAISE EXCEPTION 'remaining credit failed for the wrong reason: %', v_error;
    END IF;
  END;
  IF EXISTS (
    SELECT 1 FROM public.role_permissions
    WHERE role_code = 'accountant' AND permission_code = 'ar.credit.override'
  ) THEN
    RAISE EXCEPTION 'accountant can override a credit limit';
  END IF;
END;
$$;

-- Fulfilment reversal quantities and statuses.
SELECT public.create_sales_order(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'C001' AND company_id = (SELECT company_a FROM p2)),
  '2027-01-07',
  '[{"description":"Reverse full","quantity":"5","unit_price":"5"}]'::jsonb
);
SELECT public.create_sales_order(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'C001' AND company_id = (SELECT company_a FROM p2)),
  '2027-01-08',
  '[{"description":"Reverse partial","quantity":"10","unit_price":"5"}]'::jsonb
);
SELECT public.create_sales_order(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'C001' AND company_id = (SELECT company_a FROM p2)),
  '2027-01-09',
  '[{"description":"Reverse invoiced","quantity":"10","unit_price":"5"}]'::jsonb
);

DO $$
DECLARE
  v_order uuid;
  v_line uuid;
  v_fulfilment uuid;
  v_second uuid;
  v_error text;
BEGIN
  SELECT o.id, l.id INTO v_order, v_line
  FROM public.sales_orders o JOIN public.sales_order_lines l ON l.order_id = o.id
  WHERE o.company_id = (SELECT company_a FROM p2) AND o.order_date = '2027-01-07';
  v_fulfilment := public.fulfil_sales_order(
    v_order, '2027-01-07',
    jsonb_build_array(jsonb_build_object('order_line_id', v_line, 'quantity', '5')),
    'reverse-full-1'
  );
  PERFORM public.reverse_sales_order_fulfilment(v_order, v_fulfilment, 'entered in error');
  IF (SELECT fulfilled_quantity FROM public.sales_order_lines WHERE id = v_line) <> 0
     OR (SELECT quantity - fulfilled_quantity FROM public.sales_order_lines WHERE id = v_line) <> 5
     OR (SELECT fulfilment_status FROM public.sales_orders WHERE id = v_order) <> 'unfulfilled'
     OR (SELECT status FROM public.sales_order_fulfilments WHERE id = v_fulfilment) <> 'reversed'
     OR (SELECT invoiced_quantity FROM public.sales_order_lines WHERE id = v_line) <> 0 THEN
    RAISE EXCEPTION 'full fulfilment reversal left incorrect quantities or status';
  END IF;
  BEGIN
    PERFORM public.reverse_sales_order_fulfilment(v_order, v_fulfilment, 'again');
    RAISE EXCEPTION 'second reversal should have failed';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'second reversal should have failed' THEN RAISE; END IF;
    IF v_error <> 'only a posted fulfilment can be reversed' THEN
      RAISE EXCEPTION 'second reversal failed for the wrong reason: %', v_error;
    END IF;
  END;

  SELECT o.id, l.id INTO v_order, v_line
  FROM public.sales_orders o JOIN public.sales_order_lines l ON l.order_id = o.id
  WHERE o.company_id = (SELECT company_a FROM p2) AND o.order_date = '2027-01-08';
  PERFORM public.fulfil_sales_order(
    v_order, '2027-01-08',
    jsonb_build_array(jsonb_build_object('order_line_id', v_line, 'quantity', '4')),
    'reverse-partial-1'
  );
  v_fulfilment := public.fulfil_sales_order(
    v_order, '2027-01-08',
    jsonb_build_array(jsonb_build_object('order_line_id', v_line, 'quantity', '3')),
    'reverse-partial-2'
  );
  IF (SELECT fulfilment_status FROM public.sales_orders WHERE id = v_order) <> 'partial' THEN
    RAISE EXCEPTION 'partial fulfilment status was not partial';
  END IF;
  PERFORM public.reverse_sales_order_fulfilment(v_order, v_fulfilment, 'partial correction');
  IF (SELECT fulfilled_quantity FROM public.sales_order_lines WHERE id = v_line) <> 4
     OR (SELECT quantity - fulfilled_quantity FROM public.sales_order_lines WHERE id = v_line) <> 6
     OR (SELECT fulfilment_status FROM public.sales_orders WHERE id = v_order) <> 'partial' THEN
    RAISE EXCEPTION 'partial fulfilment reversal left incorrect quantities or status';
  END IF;

  SELECT o.id, l.id INTO v_order, v_line
  FROM public.sales_orders o JOIN public.sales_order_lines l ON l.order_id = o.id
  WHERE o.company_id = (SELECT company_a FROM p2) AND o.order_date = '2027-01-09';
  v_fulfilment := public.fulfil_sales_order(
    v_order, '2027-01-09',
    jsonb_build_array(jsonb_build_object('order_line_id', v_line, 'quantity', '4')),
    'reverse-invoice-1'
  );
  v_second := public.fulfil_sales_order(
    v_order, '2027-01-09',
    jsonb_build_array(jsonb_build_object('order_line_id', v_line, 'quantity', '4')),
    'reverse-invoice-2'
  );
  PERFORM public.create_invoice_from_order(
    v_order, '2027-01-09',
    jsonb_build_array(jsonb_build_object('order_line_id', v_line, 'quantity', '3'))
  );
  IF (SELECT invoiced_quantity FROM public.sales_order_lines WHERE id = v_line) <> 3
     OR (SELECT fulfilled_quantity FROM public.sales_order_lines WHERE id = v_line) <> 8 THEN
    RAISE EXCEPTION 'invoice from order changed fulfilment unexpectedly';
  END IF;

  PERFORM public.reverse_sales_order_fulfilment(v_order, v_second, 'still above invoiced quantity');
  IF (SELECT fulfilled_quantity FROM public.sales_order_lines WHERE id = v_line) <> 4
     OR (SELECT invoiced_quantity FROM public.sales_order_lines WHERE id = v_line) <> 3
     OR (SELECT fulfilment_status FROM public.sales_orders WHERE id = v_order) <> 'partial' THEN
    RAISE EXCEPTION 'reversal above invoiced quantity left incorrect quantities';
  END IF;

  BEGIN
    PERFORM public.reverse_sales_order_fulfilment(v_order, v_fulfilment, 'would fall below invoiced');
    RAISE EXCEPTION 'reversal below invoiced quantity should have failed';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'reversal below invoiced quantity should have failed' THEN RAISE; END IF;
    IF v_error <> 'fulfilment cannot be reversed below the invoiced quantity' THEN
      RAISE EXCEPTION 'below-invoice reversal failed for the wrong reason: %', v_error;
    END IF;
  END;
  IF (SELECT fulfilled_quantity FROM public.sales_order_lines WHERE id = v_line) <> 4
     OR (SELECT status FROM public.sales_order_fulfilments WHERE id = v_fulfilment) <> 'posted' THEN
    RAISE EXCEPTION 'rejected reversal changed fulfilment quantities or status';
  END IF;
END;
$$;

CREATE TEMP TABLE reversal_guard AS
SELECT f.id AS fulfilment_id, f.order_id, l.id AS line_id, l.fulfilled_quantity
FROM public.sales_order_fulfilments f
JOIN public.sales_order_lines l ON l.order_id = f.order_id
WHERE f.company_id = (SELECT company_a FROM p2)
  AND f.idempotency_key = 'reverse-invoice-1';
GRANT SELECT ON reversal_guard TO authenticated;

SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000005', false);
DO $$
DECLARE
  v_error text;
BEGIN
  BEGIN
    PERFORM public.reverse_sales_order_fulfilment((SELECT order_id FROM reversal_guard), (SELECT fulfilment_id FROM reversal_guard), 'viewer reversal');
    RAISE EXCEPTION 'unauthorized reversal should have failed';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'unauthorized reversal should have failed' THEN RAISE; END IF;
    IF v_error <> 'sales order or fulfilment not found' THEN
      RAISE EXCEPTION 'unauthorized reversal failed for the wrong reason: %', v_error;
    END IF;
  END;
END;
$$;

SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000003', false);
DO $$
DECLARE
  v_error text;
BEGIN
  BEGIN
    PERFORM public.reverse_sales_order_fulfilment((SELECT order_id FROM reversal_guard), (SELECT fulfilment_id FROM reversal_guard), 'other company');
    RAISE EXCEPTION 'cross-company reversal should have failed';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'cross-company reversal should have failed' THEN RAISE; END IF;
    IF v_error <> 'sales order or fulfilment not found' THEN
      RAISE EXCEPTION 'cross-company reversal failed for the wrong reason: %', v_error;
    END IF;
  END;
  IF EXISTS (SELECT 1 FROM public.sales_order_fulfilments WHERE id = (SELECT fulfilment_id FROM reversal_guard)) THEN
    RAISE EXCEPTION 'Phase Two B can read a Phase Two A fulfilment';
  END IF;
END;
$$;

SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false);
DO $$
BEGIN
  IF (SELECT status FROM public.sales_order_fulfilments WHERE id = (SELECT fulfilment_id FROM reversal_guard)) <> 'posted'
     OR (SELECT fulfilled_quantity FROM public.sales_order_lines WHERE id = (SELECT line_id FROM reversal_guard))
        <> (SELECT fulfilled_quantity FROM reversal_guard) THEN
    RAISE EXCEPTION 'rejected reversal changed the posted fulfilment';
  END IF;
  IF (SELECT count(*) FROM public.journal_entries WHERE source_type = 'sales_order_fulfilment') <> 0 THEN
    RAISE EXCEPTION 'fulfilment created a journal';
  END IF;
END;
$$;

-- Typed fulfilment outcomes, reversal ownership, credit-limit audit, and invoice policy.
SELECT public.create_sales_order(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'C001' AND company_id = (SELECT company_a FROM p2)),
  '2027-01-12',
  '[{"description":"Retry reverse","quantity":"4","unit_price":"5"}]'::jsonb
);
SELECT public.create_sales_order(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'C001' AND company_id = (SELECT company_a FROM p2)),
  '2027-01-13',
  '[{"description":"Other order","quantity":"2","unit_price":"5"}]'::jsonb
);
SELECT public.create_sales_order(
  (SELECT company_a FROM p2),
  (SELECT id FROM public.customers WHERE customer_code = 'C001' AND company_id = (SELECT company_a FROM p2)),
  '2027-01-14',
  '[{"description":"Invoice before fulfilment","quantity":"3","unit_price":"5"}]'::jsonb
);

DO $$
DECLARE
  v_order uuid;
  v_line uuid;
  v_other_order uuid;
  v_other_fulfilment uuid;
  v_other_line uuid;
  v_result jsonb;
  v_fulfilment uuid;
  v_partial uuid;
  v_error text;
  v_count integer;
  v_status text;
  v_key text;
BEGIN
  SELECT o.id, l.id INTO v_order, v_line
  FROM public.sales_orders o
  JOIN public.sales_order_lines l ON l.order_id = o.id
  WHERE o.company_id = (SELECT company_a FROM p2) AND o.order_date = '2027-01-12';

  v_result := public.fulfil_sales_order_result(
    v_order, '2027-01-12',
    jsonb_build_array(jsonb_build_object('order_line_id', v_line, 'quantity', '2')),
    'retry-active-1'
  );
  IF v_result ->> 'outcome' <> 'created' THEN
    RAISE EXCEPTION 'new fulfilment outcome expected created, got %', v_result;
  END IF;
  v_fulfilment := (v_result ->> 'fulfilment_id')::uuid;

  v_result := public.fulfil_sales_order_result(
    v_order, '2027-01-12',
    jsonb_build_array(jsonb_build_object('order_line_id', v_line, 'quantity', '2')),
    'retry-active-1'
  );
  IF v_result ->> 'outcome' <> 'replayed' OR (v_result ->> 'fulfilment_id')::uuid <> v_fulfilment THEN
    RAISE EXCEPTION 'active replay did not return the original fulfilment: %', v_result;
  END IF;

  v_result := public.fulfil_sales_order_result(
    v_order, '2027-01-12',
    jsonb_build_array(jsonb_build_object('order_line_id', v_line, 'quantity', '1')),
    'retry-active-1'
  );
  IF v_result ->> 'outcome' <> 'conflict' OR v_result ->> 'reason' <> 'fulfilment idempotency conflict' THEN
    RAISE EXCEPTION 'changed payload did not return a conflict: %', v_result;
  END IF;

  v_partial := public.fulfil_sales_order(
    v_order, '2027-01-12',
    jsonb_build_array(jsonb_build_object('order_line_id', v_line, 'quantity', '2')),
    'retry-partial-1'
  );
  PERFORM public.reverse_sales_order_fulfilment(v_order, v_partial, 'partial reverse');
  v_result := public.fulfil_sales_order_result(
    v_order, '2027-01-12',
    jsonb_build_array(jsonb_build_object('order_line_id', v_line, 'quantity', '2')),
    'retry-partial-1'
  );
  IF v_result ->> 'outcome' <> 'reversed'
     OR (v_result ->> 'fulfilment_id')::uuid <> v_partial
     OR v_result ->> 'status' <> 'reversed'
     OR (v_result ->> 'new_key_permitted')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION 'partial reversal retry was not rejected: %', v_result;
  END IF;
  IF (SELECT status FROM public.sales_order_fulfilments WHERE id = v_partial) <> 'reversed'
     OR (SELECT idempotency_key FROM public.sales_order_fulfilments WHERE id = v_partial) <> 'retry-partial-1' THEN
    RAISE EXCEPTION 'reversed partial fulfilment was changed by the retry';
  END IF;

  PERFORM public.reverse_sales_order_fulfilment(v_order, v_fulfilment, 'full reverse');
  v_result := public.fulfil_sales_order_result(
    v_order, '2027-01-12',
    jsonb_build_array(jsonb_build_object('order_line_id', v_line, 'quantity', '2')),
    'retry-active-1'
  );
  IF v_result ->> 'outcome' <> 'reversed'
     OR v_result ->> 'reason' <> 'fulfilment idempotency key belongs to a reversed fulfilment' THEN
    RAISE EXCEPTION 'full reversal retry was not rejected: %', v_result;
  END IF;
  SELECT count(*) INTO v_count FROM public.sales_order_fulfilments WHERE order_id = v_order AND status = 'posted';
  IF v_count <> 0 OR (SELECT fulfilled_quantity FROM public.sales_order_lines WHERE id = v_line) <> 0 THEN
    RAISE EXCEPTION 'reversal retry created a fulfilment or changed quantity';
  END IF;

  v_result := public.fulfil_sales_order_result(
    v_order, '2027-01-12',
    jsonb_build_array(jsonb_build_object('order_line_id', v_line, 'quantity', '4')),
    'retry-new-key-1'
  );
  IF v_result ->> 'outcome' <> 'created' THEN
    RAISE EXCEPTION 'new key after reversal should create a fulfilment: %', v_result;
  END IF;

  BEGIN
    PERFORM public.fulfil_sales_order(
      v_order, '2027-01-12',
      jsonb_build_array(jsonb_build_object('order_line_id', v_line, 'quantity', '1')),
      'retry-new-key-2'
    );
    RAISE EXCEPTION 'new key without remaining quantity should have failed';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'new key without remaining quantity should have failed' THEN RAISE; END IF;
    IF v_error <> 'sales order is already fully fulfilled' THEN
      RAISE EXCEPTION 'exhausted reversal retry failed for the wrong reason: %', v_error;
    END IF;
  END;

  SELECT o.id, l.id INTO v_other_order, v_other_line
  FROM public.sales_orders o
  JOIN public.sales_order_lines l ON l.order_id = o.id
  WHERE o.company_id = (SELECT company_a FROM p2) AND o.order_date = '2027-01-13';
  v_other_fulfilment := public.fulfil_sales_order(
    v_other_order, '2027-01-13',
    jsonb_build_array(jsonb_build_object('order_line_id', v_other_line, 'quantity', '1')),
    'other-order-1'
  );

  v_result := public.reverse_sales_order_fulfilment_result(v_other_order, v_other_fulfilment, 'correct order');
  IF v_result ->> 'outcome' <> 'reversed' THEN
    RAISE EXCEPTION 'correct order reversal failed: %', v_result;
  END IF;

  v_result := public.reverse_sales_order_fulfilment_result(v_order, v_other_fulfilment, 'wrong order');
  IF v_result ->> 'outcome' <> 'wrong_order' THEN
    RAISE EXCEPTION 'fulfilment from another order was not rejected: %', v_result;
  END IF;

  v_result := public.reverse_sales_order_fulfilment_result(v_order, '00000000-0000-4000-8000-000000000066', 'missing');
  IF v_result ->> 'outcome' <> 'not_found' THEN
    RAISE EXCEPTION 'missing fulfilment was not rejected: %', v_result;
  END IF;

  v_result := public.reverse_sales_order_fulfilment_result(v_other_order, v_other_fulfilment, 'again');
  IF v_result ->> 'outcome' <> 'already_reversed' THEN
    RAISE EXCEPTION 'second reversal was not rejected: %', v_result;
  END IF;

  SELECT status, idempotency_key INTO v_status, v_key
  FROM public.sales_order_fulfilments WHERE id = v_fulfilment;
  IF v_status <> 'reversed' OR v_key <> 'retry-active-1' THEN
    RAISE EXCEPTION 'reversed fulfilment audit record changed';
  END IF;
END;
$$;

CREATE TEMP TABLE reversal_owner AS
SELECT
  (SELECT id FROM public.sales_orders WHERE company_id = (SELECT company_a FROM p2) AND order_date = '2027-01-13') AS order_id,
  (SELECT id FROM public.sales_order_fulfilments WHERE idempotency_key = 'other-order-1') AS fulfilment_id;
GRANT SELECT ON reversal_owner TO authenticated;

SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000003', false);
DO $$
DECLARE
  v_result jsonb;
BEGIN
  v_result := public.reverse_sales_order_fulfilment_result(
    (SELECT order_id FROM reversal_owner),
    (SELECT fulfilment_id FROM reversal_owner),
    'cross company'
  );
  IF v_result ->> 'outcome' <> 'not_found' THEN
    RAISE EXCEPTION 'cross-company reversal leaked a fulfilment: %', v_result;
  END IF;
END;
$$;

SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000005', false);
DO $$
DECLARE
  v_result jsonb;
BEGIN
  v_result := public.reverse_sales_order_fulfilment_result(
    (SELECT order_id FROM reversal_guard),
    (SELECT fulfilment_id FROM reversal_guard),
    'viewer'
  );
  IF v_result ->> 'outcome' <> 'not_found' THEN
    RAISE EXCEPTION 'unauthorized reversal was not rejected: %', v_result;
  END IF;
END;
$$;

SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false);

DO $$
DECLARE
  v_order uuid;
  v_line uuid;
  v_invoice uuid;
BEGIN
  SELECT o.id, l.id INTO v_order, v_line
  FROM public.sales_orders o
  JOIN public.sales_order_lines l ON l.order_id = o.id
  WHERE o.company_id = (SELECT company_a FROM p2) AND o.order_date = '2027-01-14';
  IF (SELECT fulfilled_quantity FROM public.sales_order_lines WHERE id = v_line) <> 0 THEN
    RAISE EXCEPTION 'invoice policy fixture was already fulfilled';
  END IF;
  v_invoice := public.create_invoice_from_order(
    v_order, '2027-01-14',
    jsonb_build_array(jsonb_build_object('order_line_id', v_line, 'quantity', '2'))
  );
  IF v_invoice IS NULL
     OR (SELECT invoiced_quantity FROM public.sales_order_lines WHERE id = v_line) <> 2
     OR (SELECT fulfilled_quantity FROM public.sales_order_lines WHERE id = v_line) <> 0 THEN
    RAISE EXCEPTION 'current order invoice policy no longer allows invoicing before fulfilment';
  END IF;
END;
$$;

SELECT public.create_customer(
  (SELECT company_a FROM p2), 'CAUDIT', 'Audit customer', 'business', 'local', NULL, 'MYR',
  NULL, NULL, NULL, NULL, NULL, NULL, NULL
);

DO $$
DECLARE
  v_customer uuid;
  v_before jsonb;
  v_after jsonb;
  v_count integer;
  v_error text;
BEGIN
  SELECT id INTO v_customer FROM public.customers
  WHERE customer_code = 'CAUDIT' AND company_id = (SELECT company_a FROM p2);

  PERFORM public.update_customer(v_customer, 'Audit customer', NULL, NULL, NULL, 100, false);
  SELECT before_state, after_state INTO v_before, v_after
  FROM public.audit_events
  WHERE action = 'customer.credit_limit.updated'
    AND entity_id = v_customer::text
    AND before_state -> 'credit_limit' = 'null'::jsonb
    AND (after_state ->> 'credit_limit')::numeric = 100;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'NULL to positive credit audit was missing';
  END IF;
  IF v_after ->> 'customer_id' <> v_customer::text
     OR v_after ->> 'company_id' <> (SELECT company_a FROM p2)::text
     OR v_after ->> 'change_source' <> 'customer.update'
     OR v_after ->> 'change_kind' <> 'ordinary_update' THEN
    RAISE EXCEPTION 'credit audit omitted required fields: %', v_after;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.audit_events
    WHERE action = 'customer.credit_limit.updated'
      AND entity_id = v_customer::text
      AND actor_user_id = 'a2000000-0000-0000-0000-000000000001'
      AND created_at IS NOT NULL
  ) THEN
    RAISE EXCEPTION 'credit audit omitted the actor or timestamp';
  END IF;

  PERFORM public.update_customer(v_customer, 'Audit customer', NULL, NULL, NULL, 0, false);
  SELECT before_state, after_state INTO v_before, v_after
  FROM public.audit_events
  WHERE action = 'customer.credit_limit.updated'
    AND entity_id = v_customer::text
    AND (before_state ->> 'credit_limit')::numeric = 100
    AND (after_state ->> 'credit_limit')::numeric = 0;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'positive to zero credit audit was missing';
  END IF;

  PERFORM public.update_customer(v_customer, 'Audit customer', NULL, NULL, NULL, NULL, true);
  SELECT before_state, after_state INTO v_before, v_after
  FROM public.audit_events
  WHERE action = 'customer.credit_limit.updated'
    AND entity_id = v_customer::text
    AND (before_state ->> 'credit_limit')::numeric = 0
    AND after_state -> 'credit_limit' = 'null'::jsonb;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'zero to NULL credit audit was missing';
  END IF;

  PERFORM public.update_customer(v_customer, 'Audit customer', NULL, NULL, NULL, 40, false);
  PERFORM public.update_customer(v_customer, 'Audit customer', NULL, NULL, NULL, 75, false);
  SELECT before_state, after_state INTO v_before, v_after
  FROM public.audit_events
  WHERE action = 'customer.credit_limit.updated'
    AND entity_id = v_customer::text
    AND (before_state ->> 'credit_limit')::numeric = 40
    AND (after_state ->> 'credit_limit')::numeric = 75;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'positive to positive credit audit was missing';
  END IF;

  SELECT count(*) INTO v_count FROM public.audit_events
  WHERE action = 'customer.credit_limit.updated' AND entity_id = v_customer::text;
  PERFORM public.update_customer(v_customer, 'Audit customer renamed', NULL, NULL, NULL, NULL, false);
  IF (SELECT count(*) FROM public.audit_events WHERE action = 'customer.credit_limit.updated' AND entity_id = v_customer::text) <> v_count THEN
    RAISE EXCEPTION 'update without a credit-limit change wrote a credit audit event';
  END IF;
  IF (SELECT credit_limit FROM public.customer_credit_limits WHERE customer_id = v_customer) <> 75 THEN
    RAISE EXCEPTION 'update without a credit-limit change altered the limit';
  END IF;
END;
$$;

CREATE TEMP TABLE audit_customer AS
SELECT id FROM public.customers
WHERE customer_code = 'CAUDIT' AND company_id = (SELECT company_a FROM p2);
GRANT SELECT ON audit_customer TO authenticated;

SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000005', false);
DO $$
DECLARE
  v_customer uuid;
  v_error text;
BEGIN
  SELECT id INTO v_customer FROM audit_customer;
  BEGIN
    PERFORM public.update_customer(v_customer, 'Audit customer', NULL, NULL, NULL, 10, false);
    RAISE EXCEPTION 'unauthorized credit-limit update should have failed';
  EXCEPTION WHEN others THEN
    GET STACKED DIAGNOSTICS v_error = MESSAGE_TEXT;
    IF v_error = 'unauthorized credit-limit update should have failed' THEN RAISE; END IF;
    IF v_error <> 'permission denied: ar.customer.update' THEN
      RAISE EXCEPTION 'unauthorized credit-limit update failed for the wrong reason: %', v_error;
    END IF;
  END;
END;
$$;

SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false);
DO $$
BEGIN
  IF (SELECT credit_limit FROM public.customer_credit_limits WHERE customer_id = (SELECT id FROM audit_customer)) <> 75 THEN
    RAISE EXCEPTION 'unauthorized credit-limit update changed the limit';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.audit_events WHERE action = 'credit.override') THEN
    RAISE EXCEPTION 'authorized credit override audit is missing';
  END IF;
  BEGIN
    UPDATE public.audit_events SET action = 'changed' WHERE action = 'customer.credit_limit.updated';
    RAISE EXCEPTION 'audit update should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'audit update should have failed' THEN RAISE; END IF;
    IF SQLERRM <> 'permission denied for table audit_events' AND SQLERRM <> 'audit_events is immutable' THEN
      RAISE EXCEPTION 'audit update failed for the wrong reason: %', SQLERRM;
    END IF;
  END;
END;
$$;

RESET ROLE;
