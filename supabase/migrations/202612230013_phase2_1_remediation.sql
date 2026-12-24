-- Phase 2.1 remediation for fulfilment idempotency and credit-position reporting.
-- Historical migrations, including 202612230012, are not modified after this file is added.
-- This file replaces the fulfilment function so a reused idempotency key must match the original request.

ALTER TABLE public.sales_order_fulfilments
  ADD COLUMN IF NOT EXISTS request_hash text,
  ADD COLUMN IF NOT EXISTS request_canonical text;

CREATE OR REPLACE FUNCTION public.fulfilment_request_canonical(
  p_order_id uuid,
  p_fulfilment_date date,
  p_lines jsonb
)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
SET search_path = public, pg_temp
AS $$
DECLARE
  v_lines text;
BEGIN
  IF p_order_id IS NULL OR p_fulfilment_date IS NULL THEN
    RAISE EXCEPTION 'fulfilment request identity is incomplete';
  END IF;
  IF jsonb_typeof(p_lines) <> 'array' OR jsonb_array_length(p_lines) < 1 THEN
    RAISE EXCEPTION 'fulfilment requires at least one line';
  END IF;

  SELECT string_agg(
    (item ->> 'order_line_id') || ':' || to_char((item ->> 'quantity')::numeric(20,4), 'FM9999999999999990.0000'),
    ',' ORDER BY item ->> 'order_line_id', item ->> 'quantity'
  )
  INTO v_lines
  FROM jsonb_array_elements(p_lines) AS item;

  IF v_lines IS NULL OR EXISTS (
    SELECT 1
    FROM jsonb_array_elements(p_lines) AS item
    WHERE item ->> 'order_line_id' IS NULL OR item ->> 'quantity' IS NULL
  ) THEN
    RAISE EXCEPTION 'fulfilment request identity is incomplete';
  END IF;

  RETURN p_order_id::text || '|' || p_fulfilment_date::text || '|' || v_lines;
END;
$$;

CREATE OR REPLACE FUNCTION public.fulfilment_request_hash(
  p_order_id uuid,
  p_fulfilment_date date,
  p_lines jsonb
)
RETURNS text
LANGUAGE sql
IMMUTABLE
SET search_path = public, extensions, pg_temp
AS $$
  SELECT encode(digest(public.fulfilment_request_canonical(p_order_id, p_fulfilment_date, p_lines), 'sha256'), 'hex');
$$;

UPDATE public.sales_order_fulfilments f
SET
  request_canonical = public.fulfilment_request_canonical(
    f.order_id,
    f.fulfilment_date,
    COALESCE((
      SELECT jsonb_agg(jsonb_build_object('order_line_id', l.order_line_id, 'quantity', l.quantity) ORDER BY l.order_line_id)
      FROM public.sales_order_fulfilment_lines l
      WHERE l.fulfilment_id = f.id
    ), '[]'::jsonb)
  ),
  request_hash = public.fulfilment_request_hash(
    f.order_id,
    f.fulfilment_date,
    COALESCE((
      SELECT jsonb_agg(jsonb_build_object('order_line_id', l.order_line_id, 'quantity', l.quantity) ORDER BY l.order_line_id)
      FROM public.sales_order_fulfilment_lines l
      WHERE l.fulfilment_id = f.id
    ), '[]'::jsonb)
  )
WHERE f.request_hash IS NULL
  AND EXISTS (SELECT 1 FROM public.sales_order_fulfilment_lines l WHERE l.fulfilment_id = f.id);

CREATE OR REPLACE FUNCTION public.fulfil_sales_order(
  p_order_id uuid,
  p_fulfilment_date date,
  p_lines jsonb,
  p_idempotency_key text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
DECLARE
  v_order public.sales_orders%ROWTYPE;
  v_existing public.sales_order_fulfilments%ROWTYPE;
  v_id uuid;
  v_item jsonb;
  v_line public.sales_order_lines%ROWTYPE;
  v_qty numeric(20,4);
  v_remaining numeric(20,4);
  v_key text;
  v_canonical text;
  v_hash text;
BEGIN
  v_key := NULLIF(trim(COALESCE(p_idempotency_key, '')), '');

  SELECT * INTO v_order FROM public.sales_orders WHERE id = p_order_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'sales order not found'; END IF;
  PERFORM public.require_permission(v_order.company_id, 'ar.order.create');
  PERFORM public.ar_require_customer(v_order.company_id, v_order.customer_id);

  IF p_fulfilment_date IS NULL THEN
    RAISE EXCEPTION 'fulfilment date is required';
  END IF;
  v_canonical := public.fulfilment_request_canonical(p_order_id, p_fulfilment_date, p_lines);
  v_hash := encode(digest(v_canonical, 'sha256'), 'hex');

  IF v_key IS NOT NULL THEN
    PERFORM pg_advisory_xact_lock(hashtext(v_order.company_id::text), hashtext(v_key));
  END IF;

  SELECT * INTO v_order FROM public.sales_orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'sales order not found'; END IF;

  IF v_key IS NOT NULL THEN
    SELECT * INTO v_existing
    FROM public.sales_order_fulfilments
    WHERE company_id = v_order.company_id AND idempotency_key = v_key
    FOR UPDATE;
    IF FOUND THEN
      IF v_existing.request_hash IS NOT DISTINCT FROM v_hash THEN
        RETURN v_existing.id;
      END IF;
      RAISE EXCEPTION 'fulfilment idempotency conflict';
    END IF;
  END IF;

  IF v_order.status <> 'open' THEN
    RAISE EXCEPTION 'sales order is not open';
  END IF;
  IF v_order.fulfilment_status = 'fulfilled' THEN
    RAISE EXCEPTION 'sales order is already fully fulfilled';
  END IF;

  INSERT INTO public.sales_order_fulfilments (
    company_id, order_id, fulfilment_number, fulfilment_date, idempotency_key,
    request_hash, request_canonical, created_by
  ) VALUES (
    v_order.company_id, v_order.id,
    public.next_document_number(v_order.company_id, 'sales_order_fulfilment', 'SF-'),
    p_fulfilment_date, v_key, v_hash, v_canonical, auth.uid()
  ) RETURNING id INTO v_id;

  FOR v_item IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
    SELECT * INTO v_line
    FROM public.sales_order_lines
    WHERE id = (v_item ->> 'order_line_id')::uuid
    FOR UPDATE;
    IF NOT FOUND OR v_line.order_id <> p_order_id OR v_line.company_id <> v_order.company_id THEN
      RAISE EXCEPTION 'order line does not belong to this order';
    END IF;
    v_qty := (v_item ->> 'quantity')::numeric(20,4);
    v_remaining := v_line.quantity - v_line.fulfilled_quantity;
    IF v_qty IS NULL OR v_qty <= 0 THEN
      RAISE EXCEPTION 'fulfilled quantity must be greater than zero';
    END IF;
    IF v_qty > v_line.quantity THEN
      RAISE EXCEPTION 'fulfilment exceeds the ordered quantity';
    END IF;
    IF v_qty > v_remaining THEN
      RAISE EXCEPTION 'fulfilment exceeds the remaining quantity';
    END IF;

    INSERT INTO public.sales_order_fulfilment_lines (company_id, fulfilment_id, order_line_id, quantity)
    VALUES (v_order.company_id, v_id, v_line.id, v_qty);

    UPDATE public.sales_order_lines
    SET fulfilled_quantity = fulfilled_quantity + v_qty
    WHERE id = v_line.id;
  END LOOP;

  PERFORM public.refresh_sales_order_fulfilment(p_order_id);
  PERFORM public.write_audit(
    v_order.company_id, 'sales_order.fulfilled', 'sales_order', p_order_id::text, NULL,
    jsonb_build_object(
      'fulfilment_id', v_id,
      'fulfilment_date', p_fulfilment_date,
      'request_hash', v_hash
    )
  );
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.ar_credit_exposure(p_customer_id uuid)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_invoices numeric(20,4);
  v_debits numeric(20,4);
  v_advances numeric(20,4);
BEGIN
  SELECT COALESCE(sum(round(outstanding_amount * exchange_rate, 4)), 0) INTO v_invoices
  FROM public.sales_invoices
  WHERE customer_id = p_customer_id
    AND status IN ('posted', 'partially_paid', 'overdue', 'paid', 'credited')
    AND outstanding_amount > 0;

  SELECT COALESCE(sum(round(outstanding_amount * exchange_rate, 4)), 0) INTO v_debits
  FROM public.sales_debit_notes
  WHERE customer_id = p_customer_id
    AND status = 'posted'
    AND invoice_id IS NULL
    AND outstanding_amount > 0;

  SELECT COALESCE(sum(round(unallocated_amount * exchange_rate, 4)), 0) INTO v_advances
  FROM public.customer_receipts
  WHERE customer_id = p_customer_id
    AND status = 'posted'
    AND unallocated_amount > 0;

  RETURN v_invoices + v_debits - v_advances;
END;
$$;

CREATE OR REPLACE FUNCTION public.ar_credit_position(p_customer_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_company_id uuid;
  v_limit numeric(20,4);
  v_invoices numeric(20,4);
  v_debits numeric(20,4);
  v_advances numeric(20,4);
  v_allocated numeric(20,4);
  v_outstanding numeric(20,4);
  v_exposure numeric(20,4);
BEGIN
  SELECT company_id INTO v_company_id FROM public.customers WHERE id = p_customer_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'customer not found'; END IF;
  IF NOT (
    public.has_permission(v_company_id, 'ar.customer.read')
    OR public.has_permission(v_company_id, 'ar.statement.read')
  ) THEN
    RAISE EXCEPTION 'permission denied: ar.customer.read';
  END IF;

  SELECT credit_limit INTO v_limit
  FROM public.customer_credit_limits
  WHERE customer_id = p_customer_id AND company_id = v_company_id;

  SELECT COALESCE(sum(round(outstanding_amount * exchange_rate, 4)), 0) INTO v_invoices
  FROM public.sales_invoices
  WHERE customer_id = p_customer_id
    AND status IN ('posted', 'partially_paid', 'overdue', 'paid', 'credited')
    AND outstanding_amount > 0;

  SELECT COALESCE(sum(round(outstanding_amount * exchange_rate, 4)), 0) INTO v_debits
  FROM public.sales_debit_notes
  WHERE customer_id = p_customer_id
    AND status = 'posted'
    AND invoice_id IS NULL
    AND outstanding_amount > 0;

  SELECT COALESCE(sum(round(unallocated_amount * exchange_rate, 4)), 0) INTO v_advances
  FROM public.customer_receipts
  WHERE customer_id = p_customer_id
    AND status = 'posted'
    AND unallocated_amount > 0;

  SELECT COALESCE(sum(round(a.amount * r.exchange_rate, 4)), 0) INTO v_allocated
  FROM public.customer_receipt_allocations a
  JOIN public.customer_receipts r ON r.id = a.receipt_id
  WHERE r.customer_id = p_customer_id
    AND r.status = 'posted'
    AND a.status = 'posted';

  v_outstanding := v_invoices + v_debits;
  v_exposure := v_outstanding - v_advances;

  RETURN jsonb_build_object(
    'outstanding_receivables', v_outstanding,
    'unallocated_advances', v_advances,
    'allocated_receipts', v_allocated,
    'available_prepaid_funds', v_advances,
    'credit_exposure', v_exposure,
    'credit_limit', v_limit,
    'remaining_credit', CASE WHEN v_limit IS NULL THEN NULL ELSE v_limit - v_exposure END
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.assert_customer_credit(
  p_company_id uuid,
  p_customer_id uuid,
  p_additional numeric,
  p_override boolean,
  p_reason text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_limit numeric(20,4);
  v_exposure numeric(20,4);
BEGIN
  SELECT credit_limit INTO v_limit
  FROM public.customer_credit_limits
  WHERE customer_id = p_customer_id AND company_id = p_company_id
  FOR UPDATE;

  IF v_limit IS NULL THEN
    RETURN;
  END IF;

  -- Unallocated advances reduce credit exposure. They do not settle an invoice.
  -- Allocation is still required before a receipt is treated as payment.
  v_exposure := public.ar_credit_exposure(p_customer_id);
  IF v_exposure + COALESCE(p_additional, 0) <= v_limit THEN
    RETURN;
  END IF;

  IF NOT COALESCE(p_override, false) THEN
    RAISE EXCEPTION 'invoice exceeds the customer credit limit';
  END IF;
  IF NOT public.has_permission(p_company_id, 'ar.credit.override') THEN
    RAISE EXCEPTION 'permission denied: ar.credit.override';
  END IF;
  IF p_reason IS NULL OR length(trim(p_reason)) = 0 THEN
    RAISE EXCEPTION 'credit override reason is required';
  END IF;

  PERFORM public.write_audit(
    p_company_id, 'credit.override', 'customer', p_customer_id::text, NULL,
    jsonb_build_object(
      'credit_limit', v_limit,
      'exposure', v_exposure,
      'additional', p_additional,
      'reason', trim(p_reason)
    )
  );
END;
$$;

REVOKE ALL ON FUNCTION public.fulfilment_request_canonical(uuid, date, jsonb) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.fulfilment_request_hash(uuid, date, jsonb) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.fulfil_sales_order(uuid, date, jsonb, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.ar_credit_exposure(uuid) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.assert_customer_credit(uuid, uuid, numeric, boolean, text) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ar_credit_position(uuid) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.fulfil_sales_order(uuid, date, jsonb, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ar_credit_position(uuid) TO authenticated;

INSERT INTO public.schema_migrations (version)
VALUES ('202612230013_phase2_1_remediation')
ON CONFLICT (version) DO NOTHING;
