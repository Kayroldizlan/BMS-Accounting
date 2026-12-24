-- Phase 2.1 final hardening.
-- Migrations 202612230001 through 202612230013 are not modified.
-- Rollback is forward-only: restore the previous function definitions in a later migration.
-- Do not delete reversed fulfilments or reuse their idempotency keys.

CREATE OR REPLACE FUNCTION public.fulfil_sales_order_result(
  p_order_id uuid,
  p_fulfilment_date date,
  p_lines jsonb,
  p_idempotency_key text DEFAULT NULL
)
RETURNS jsonb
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
  v_available boolean;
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

  SELECT COALESCE(sum(quantity - fulfilled_quantity), 0) > 0 AND v_order.status = 'open'
    INTO v_available
  FROM public.sales_order_lines
  WHERE order_id = p_order_id;

  IF v_key IS NOT NULL THEN
    SELECT * INTO v_existing
    FROM public.sales_order_fulfilments
    WHERE company_id = v_order.company_id AND idempotency_key = v_key
    FOR UPDATE;
    IF FOUND THEN
      IF v_existing.request_hash IS DISTINCT FROM v_hash THEN
        RETURN jsonb_build_object(
          'outcome', 'conflict',
          'fulfilment_id', v_existing.id,
          'order_id', v_existing.order_id,
          'status', v_existing.status,
          'reason', 'fulfilment idempotency conflict',
          'new_key_permitted', v_available
        );
      END IF;
      IF v_existing.status = 'reversed' THEN
        RETURN jsonb_build_object(
          'outcome', 'reversed',
          'fulfilment_id', v_existing.id,
          'order_id', v_existing.order_id,
          'status', 'reversed',
          'reason', 'fulfilment idempotency key belongs to a reversed fulfilment',
          'new_key_permitted', v_available
        );
      END IF;
      RETURN jsonb_build_object(
        'outcome', 'replayed',
        'fulfilment_id', v_existing.id,
        'order_id', v_existing.order_id,
        'status', v_existing.status,
        'reason', NULL,
        'new_key_permitted', false
      );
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

  RETURN jsonb_build_object(
    'outcome', 'created',
    'fulfilment_id', v_id,
    'order_id', p_order_id,
    'status', 'posted',
    'reason', NULL,
    'new_key_permitted', false
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.fulfil_sales_order(
  p_order_id uuid,
  p_fulfilment_date date,
  p_lines jsonb,
  p_idempotency_key text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_result jsonb;
BEGIN
  v_result := public.fulfil_sales_order_result(p_order_id, p_fulfilment_date, p_lines, p_idempotency_key);
  IF v_result ->> 'outcome' IN ('created', 'replayed') THEN
    RETURN (v_result ->> 'fulfilment_id')::uuid;
  END IF;
  RAISE EXCEPTION '%', v_result ->> 'reason';
END;
$$;

CREATE OR REPLACE FUNCTION public.reverse_sales_order_fulfilment_result(
  p_order_id uuid,
  p_fulfilment_id uuid,
  p_reason text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_fulfilment public.sales_order_fulfilments%ROWTYPE;
  v_order public.sales_orders%ROWTYPE;
  v_line record;
  v_order_line public.sales_order_lines%ROWTYPE;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'authentication required';
  END IF;

  SELECT * INTO v_order FROM public.sales_orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND OR NOT public.has_permission(v_order.company_id, 'ar.order.create') THEN
    RETURN jsonb_build_object(
      'outcome', 'not_found',
      'fulfilment_id', p_fulfilment_id,
      'order_id', p_order_id,
      'status', NULL,
      'reason', 'sales order or fulfilment not found'
    );
  END IF;

  SELECT * INTO v_fulfilment
  FROM public.sales_order_fulfilments
  WHERE id = p_fulfilment_id
  FOR UPDATE;
  IF NOT FOUND OR v_fulfilment.company_id <> v_order.company_id THEN
    RETURN jsonb_build_object(
      'outcome', 'not_found',
      'fulfilment_id', p_fulfilment_id,
      'order_id', p_order_id,
      'status', NULL,
      'reason', 'sales order or fulfilment not found'
    );
  END IF;
  IF v_fulfilment.order_id <> p_order_id THEN
    RETURN jsonb_build_object(
      'outcome', 'wrong_order',
      'fulfilment_id', v_fulfilment.id,
      'order_id', p_order_id,
      'status', v_fulfilment.status,
      'reason', 'fulfilment does not belong to this sales order'
    );
  END IF;
  IF v_fulfilment.status <> 'posted' THEN
    RETURN jsonb_build_object(
      'outcome', 'already_reversed',
      'fulfilment_id', v_fulfilment.id,
      'order_id', p_order_id,
      'status', v_fulfilment.status,
      'reason', 'only a posted fulfilment can be reversed'
    );
  END IF;
  IF p_reason IS NULL OR length(trim(p_reason)) = 0 THEN
    RETURN jsonb_build_object(
      'outcome', 'blocked',
      'fulfilment_id', v_fulfilment.id,
      'order_id', p_order_id,
      'status', v_fulfilment.status,
      'reason', 'fulfilment reversal reason is required'
    );
  END IF;

  FOR v_line IN
    SELECT * FROM public.sales_order_fulfilment_lines WHERE fulfilment_id = p_fulfilment_id
  LOOP
    SELECT * INTO v_order_line FROM public.sales_order_lines WHERE id = v_line.order_line_id FOR UPDATE;
    IF v_order_line.fulfilled_quantity - v_line.quantity < v_order_line.invoiced_quantity THEN
      RETURN jsonb_build_object(
        'outcome', 'blocked',
        'fulfilment_id', v_fulfilment.id,
        'order_id', p_order_id,
        'status', v_fulfilment.status,
        'reason', 'fulfilment cannot be reversed below the invoiced quantity'
      );
    END IF;
    UPDATE public.sales_order_lines
    SET fulfilled_quantity = fulfilled_quantity - v_line.quantity
    WHERE id = v_line.order_line_id;
  END LOOP;

  UPDATE public.sales_order_fulfilments
  SET status = 'reversed', reversed_by = auth.uid(), reversed_at = now(), reversal_reason = trim(p_reason)
  WHERE id = p_fulfilment_id;

  PERFORM public.refresh_sales_order_fulfilment(p_order_id);
  PERFORM public.write_audit(
    v_fulfilment.company_id, 'sales_order.fulfilment_reversed', 'sales_order_fulfilment', p_fulfilment_id::text, NULL,
    jsonb_build_object('reason', trim(p_reason), 'order_id', p_order_id)
  );

  RETURN jsonb_build_object(
    'outcome', 'reversed',
    'fulfilment_id', p_fulfilment_id,
    'order_id', p_order_id,
    'status', 'reversed',
    'reason', NULL
  );
END;
$$;

DROP FUNCTION IF EXISTS public.reverse_sales_order_fulfilment(uuid, text);

CREATE OR REPLACE FUNCTION public.reverse_sales_order_fulfilment(
  p_order_id uuid,
  p_fulfilment_id uuid,
  p_reason text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_result jsonb;
BEGIN
  v_result := public.reverse_sales_order_fulfilment_result(p_order_id, p_fulfilment_id, p_reason);
  IF v_result ->> 'outcome' = 'reversed' THEN
    RETURN;
  END IF;
  RAISE EXCEPTION '%', v_result ->> 'reason';
END;
$$;

CREATE OR REPLACE FUNCTION public.update_customer(
  p_customer_id uuid,
  p_name text,
  p_email text DEFAULT NULL,
  p_phone text DEFAULT NULL,
  p_tin text DEFAULT NULL,
  p_credit_limit numeric DEFAULT NULL,
  p_clear_credit_limit boolean DEFAULT false
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_customer public.customers%ROWTYPE;
  v_previous numeric(20,4);
  v_next numeric(20,4);
BEGIN
  SELECT * INTO v_customer FROM public.customers WHERE id = p_customer_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'customer not found'; END IF;
  PERFORM public.require_permission(v_customer.company_id, 'ar.customer.update');
  IF p_credit_limit IS NOT NULL AND p_credit_limit < 0 THEN
    RAISE EXCEPTION 'credit limit cannot be negative';
  END IF;

  SELECT credit_limit INTO v_previous
  FROM public.customer_credit_limits
  WHERE customer_id = p_customer_id AND company_id = v_customer.company_id
  FOR UPDATE;

  UPDATE public.customers
  SET name = trim(p_name), email = p_email, phone = p_phone, tin = p_tin,
      updated_by = auth.uid(), updated_at = now()
  WHERE id = p_customer_id;

  v_next := v_previous;
  IF p_clear_credit_limit THEN
    v_next := NULL;
    UPDATE public.customer_credit_limits SET credit_limit = NULL WHERE customer_id = p_customer_id;
  ELSIF p_credit_limit IS NOT NULL THEN
    v_next := p_credit_limit;
    UPDATE public.customer_credit_limits SET credit_limit = p_credit_limit WHERE customer_id = p_customer_id;
  END IF;

  PERFORM public.write_audit(
    v_customer.company_id, 'customer.updated', 'customer', p_customer_id::text,
    jsonb_build_object('name', v_customer.name), jsonb_build_object('name', trim(p_name))
  );

  IF v_previous IS DISTINCT FROM v_next THEN
    PERFORM public.write_audit(
      v_customer.company_id,
      'customer.credit_limit.updated',
      'customer',
      p_customer_id::text,
      jsonb_build_object(
        'customer_id', p_customer_id,
        'company_id', v_customer.company_id,
        'credit_limit', v_previous,
        'change_source', 'customer.update',
        'change_kind', 'ordinary_update'
      ),
      jsonb_build_object(
        'customer_id', p_customer_id,
        'company_id', v_customer.company_id,
        'credit_limit', v_next,
        'change_source', 'customer.update',
        'change_kind', 'ordinary_update'
      )
    );
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.fulfil_sales_order_result(uuid, date, jsonb, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.fulfil_sales_order(uuid, date, jsonb, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.reverse_sales_order_fulfilment_result(uuid, uuid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.reverse_sales_order_fulfilment(uuid, uuid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.update_customer(uuid, text, text, text, text, numeric, boolean) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.fulfil_sales_order_result(uuid, date, jsonb, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.fulfil_sales_order(uuid, date, jsonb, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reverse_sales_order_fulfilment_result(uuid, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reverse_sales_order_fulfilment(uuid, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_customer(uuid, text, text, text, text, numeric, boolean) TO authenticated;

INSERT INTO public.schema_migrations (version)
VALUES ('202612230014_phase2_1_final_hardening')
ON CONFLICT (version) DO NOTHING;
