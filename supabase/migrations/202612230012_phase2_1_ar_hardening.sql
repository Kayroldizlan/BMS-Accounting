-- Phase 2.1 Accounts Receivable hardening.
-- Historical Phase 0, Phase 1, and Phase 2 migrations are not modified.
-- Phase 2 stored credit_limit = 0 as the unconfigured default, and the Phase 2
-- posting check ignored a zero limit. Those rows are recorded and then become NULL.
-- After this migration, NULL means no limit, 0 means no credit, and a positive amount is the maximum exposure.

ALTER TABLE public.customer_credit_limits
  ALTER COLUMN credit_limit DROP NOT NULL,
  ALTER COLUMN credit_limit DROP DEFAULT;

ALTER TABLE public.customer_credit_limits
  DROP CONSTRAINT IF EXISTS customer_credit_limits_credit_limit_check;

CREATE TABLE public.customer_credit_limit_conversions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  customer_id uuid NOT NULL REFERENCES public.customers (id),
  original_credit_limit numeric(20,4) NOT NULL,
  converted_credit_limit numeric(20,4),
  interpretation text NOT NULL,
  converted_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (customer_id)
);

INSERT INTO public.customer_credit_limit_conversions (
  company_id, customer_id, original_credit_limit, converted_credit_limit, interpretation
)
SELECT
  company_id,
  customer_id,
  credit_limit,
  NULL,
  'Phase 2 stored 0 as the unconfigured default and did not enforce a zero limit. Converted from 0 to NULL, meaning no configured credit ceiling.'
FROM public.customer_credit_limits
WHERE credit_limit = 0;

UPDATE public.customer_credit_limits
SET credit_limit = NULL
WHERE credit_limit = 0;

ALTER TABLE public.customer_credit_limits
  ADD CONSTRAINT customer_credit_limits_credit_limit_check
  CHECK (credit_limit IS NULL OR credit_limit >= 0);

ALTER TABLE public.sales_orders
  ADD COLUMN IF NOT EXISTS fulfilment_status text NOT NULL DEFAULT 'unfulfilled'
  CHECK (fulfilment_status IN ('unfulfilled', 'partial', 'fulfilled'));

CREATE TABLE public.sales_order_fulfilments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  order_id uuid NOT NULL REFERENCES public.sales_orders (id),
  fulfilment_number text NOT NULL,
  fulfilment_date date NOT NULL,
  status text NOT NULL DEFAULT 'posted' CHECK (status IN ('posted', 'reversed')),
  idempotency_key text,
  created_by uuid REFERENCES public.profiles (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  reversed_by uuid REFERENCES public.profiles (id),
  reversed_at timestamptz,
  reversal_reason text,
  UNIQUE (company_id, fulfilment_number),
  UNIQUE (company_id, idempotency_key)
);

CREATE TABLE public.sales_order_fulfilment_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  fulfilment_id uuid NOT NULL REFERENCES public.sales_order_fulfilments (id),
  order_line_id uuid NOT NULL REFERENCES public.sales_order_lines (id),
  quantity numeric(20,4) NOT NULL CHECK (quantity > 0),
  UNIQUE (fulfilment_id, order_line_id)
);

CREATE INDEX sales_order_fulfilments_order_idx
  ON public.sales_order_fulfilments (company_id, order_id, status);

INSERT INTO public.permissions (code, description) VALUES
  ('ar.credit.override', 'Override a customer credit limit with an audited reason')
ON CONFLICT (code) DO NOTHING;

INSERT INTO public.role_permissions (role_code, permission_code) VALUES
  ('owner', 'ar.credit.override'),
  ('admin', 'ar.credit.override')
ON CONFLICT DO NOTHING;

CREATE OR REPLACE FUNCTION public.refresh_sales_order_fulfilment(p_order_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_ordered numeric(20,4);
  v_fulfilled numeric(20,4);
BEGIN
  SELECT COALESCE(sum(quantity), 0), COALESCE(sum(fulfilled_quantity), 0)
    INTO v_ordered, v_fulfilled
  FROM public.sales_order_lines
  WHERE order_id = p_order_id;

  UPDATE public.sales_orders
  SET fulfilment_status = CASE
    WHEN v_fulfilled <= 0 THEN 'unfulfilled'
    WHEN v_fulfilled >= v_ordered THEN 'fulfilled'
    ELSE 'partial'
  END
  WHERE id = p_order_id;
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
  v_order public.sales_orders%ROWTYPE;
  v_existing uuid;
  v_id uuid;
  v_item jsonb;
  v_line public.sales_order_lines%ROWTYPE;
  v_qty numeric(20,4);
  v_remaining numeric(20,4);
BEGIN
  SELECT * INTO v_order FROM public.sales_orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'sales order not found'; END IF;
  PERFORM public.require_permission(v_order.company_id, 'ar.order.create');
  PERFORM public.ar_require_customer(v_order.company_id, v_order.customer_id);

  IF p_idempotency_key IS NOT NULL THEN
    SELECT id INTO v_existing
    FROM public.sales_order_fulfilments
    WHERE company_id = v_order.company_id AND idempotency_key = p_idempotency_key;
    IF FOUND THEN
      IF EXISTS (
        SELECT 1 FROM public.sales_order_fulfilments
        WHERE id = v_existing AND order_id <> p_order_id
      ) THEN
        RAISE EXCEPTION 'fulfilment idempotency key belongs to another sales order';
      END IF;
      RETURN v_existing;
    END IF;
  END IF;

  IF v_order.status <> 'open' THEN
    RAISE EXCEPTION 'sales order is not open';
  END IF;
  IF v_order.fulfilment_status = 'fulfilled' THEN
    RAISE EXCEPTION 'sales order is already fully fulfilled';
  END IF;
  IF p_fulfilment_date IS NULL THEN
    RAISE EXCEPTION 'fulfilment date is required';
  END IF;
  IF jsonb_typeof(p_lines) <> 'array' OR jsonb_array_length(p_lines) < 1 THEN
    RAISE EXCEPTION 'fulfilment requires at least one line';
  END IF;

  INSERT INTO public.sales_order_fulfilments (
    company_id, order_id, fulfilment_number, fulfilment_date, idempotency_key, created_by
  ) VALUES (
    v_order.company_id, v_order.id,
    public.next_document_number(v_order.company_id, 'sales_order_fulfilment', 'SF-'),
    p_fulfilment_date, p_idempotency_key, auth.uid()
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
    jsonb_build_object('fulfilment_id', v_id, 'fulfilment_date', p_fulfilment_date)
  );
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.fulfil_sales_order_line(p_order_line_id uuid, p_quantity numeric)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_order_id uuid;
BEGIN
  SELECT order_id INTO v_order_id FROM public.sales_order_lines WHERE id = p_order_line_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'order line not found'; END IF;
  PERFORM public.fulfil_sales_order(
    v_order_id,
    CURRENT_DATE,
    jsonb_build_array(jsonb_build_object('order_line_id', p_order_line_id, 'quantity', p_quantity)),
    NULL
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.reverse_sales_order_fulfilment(p_fulfilment_id uuid, p_reason text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_fulfilment public.sales_order_fulfilments%ROWTYPE;
  v_line record;
  v_order_line public.sales_order_lines%ROWTYPE;
BEGIN
  SELECT * INTO v_fulfilment FROM public.sales_order_fulfilments WHERE id = p_fulfilment_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'fulfilment not found'; END IF;
  PERFORM public.require_permission(v_fulfilment.company_id, 'ar.order.create');
  IF v_fulfilment.status <> 'posted' THEN
    RAISE EXCEPTION 'only a posted fulfilment can be reversed';
  END IF;
  IF p_reason IS NULL OR length(trim(p_reason)) = 0 THEN
    RAISE EXCEPTION 'fulfilment reversal reason is required';
  END IF;

  PERFORM 1 FROM public.sales_orders WHERE id = v_fulfilment.order_id FOR UPDATE;

  FOR v_line IN
    SELECT * FROM public.sales_order_fulfilment_lines WHERE fulfilment_id = p_fulfilment_id
  LOOP
    SELECT * INTO v_order_line FROM public.sales_order_lines WHERE id = v_line.order_line_id FOR UPDATE;
    IF v_order_line.fulfilled_quantity - v_line.quantity < v_order_line.invoiced_quantity THEN
      RAISE EXCEPTION 'fulfilment cannot be reversed below the invoiced quantity';
    END IF;
    UPDATE public.sales_order_lines
    SET fulfilled_quantity = fulfilled_quantity - v_line.quantity
    WHERE id = v_line.order_line_id;
  END LOOP;

  UPDATE public.sales_order_fulfilments
  SET status = 'reversed', reversed_by = auth.uid(), reversed_at = now(), reversal_reason = trim(p_reason)
  WHERE id = p_fulfilment_id;

  PERFORM public.refresh_sales_order_fulfilment(v_fulfilment.order_id);
  PERFORM public.write_audit(
    v_fulfilment.company_id, 'sales_order.fulfilment_reversed', 'sales_order_fulfilment', p_fulfilment_id::text, NULL,
    jsonb_build_object('reason', trim(p_reason))
  );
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

  v_exposure := public.ar_credit_exposure(p_customer_id);
  IF v_exposure + p_additional <= v_limit THEN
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

CREATE OR REPLACE FUNCTION public.create_customer(
  p_company_id uuid,
  p_code text,
  p_name text,
  p_customer_type text,
  p_residency text DEFAULT 'local',
  p_tin text DEFAULT NULL,
  p_currency text DEFAULT 'MYR',
  p_registration_no text DEFAULT NULL,
  p_sst_registration_no text DEFAULT NULL,
  p_email text DEFAULT NULL,
  p_phone text DEFAULT NULL,
  p_payment_term_id uuid DEFAULT NULL,
  p_tax_code_id uuid DEFAULT NULL,
  p_credit_limit numeric DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid;
  v_days integer := 0;
BEGIN
  PERFORM public.require_permission(p_company_id, 'ar.customer.create');
  IF p_credit_limit IS NOT NULL AND p_credit_limit < 0 THEN
    RAISE EXCEPTION 'credit limit cannot be negative';
  END IF;
  IF p_payment_term_id IS NOT NULL THEN
    SELECT days INTO v_days FROM public.payment_terms
    WHERE id = p_payment_term_id AND company_id = p_company_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'payment term does not belong to this company'; END IF;
  END IF;
  IF p_tax_code_id IS NOT NULL THEN
    PERFORM public.ar_tax_rate(p_company_id, p_tax_code_id);
  END IF;

  INSERT INTO public.customers (
    company_id, customer_code, name, customer_type, residency, tin, currency,
    registration_no, sst_registration_no, email, phone, payment_term_id, tax_code_id,
    created_by, updated_by
  ) VALUES (
    p_company_id, trim(p_code), trim(p_name), p_customer_type, p_residency, p_tin, p_currency,
    p_registration_no, p_sst_registration_no, p_email, p_phone, p_payment_term_id, p_tax_code_id,
    auth.uid(), auth.uid()
  ) RETURNING id INTO v_id;

  INSERT INTO public.customer_credit_limits (customer_id, company_id, credit_limit)
  VALUES (v_id, p_company_id, p_credit_limit);
  INSERT INTO public.customer_payment_terms (customer_id, company_id, payment_term_id, days)
  VALUES (v_id, p_company_id, p_payment_term_id, v_days);

  PERFORM public.write_audit(
    p_company_id, 'customer.created', 'customer', v_id::text, NULL,
    jsonb_build_object('code', trim(p_code), 'name', trim(p_name), 'credit_limit', p_credit_limit)
  );
  RETURN v_id;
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
BEGIN
  SELECT * INTO v_customer FROM public.customers WHERE id = p_customer_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'customer not found'; END IF;
  PERFORM public.require_permission(v_customer.company_id, 'ar.customer.update');
  IF p_credit_limit IS NOT NULL AND p_credit_limit < 0 THEN
    RAISE EXCEPTION 'credit limit cannot be negative';
  END IF;
  UPDATE public.customers
  SET name = trim(p_name), email = p_email, phone = p_phone, tin = p_tin,
      updated_by = auth.uid(), updated_at = now()
  WHERE id = p_customer_id;
  IF p_clear_credit_limit THEN
    UPDATE public.customer_credit_limits SET credit_limit = NULL WHERE customer_id = p_customer_id;
  ELSIF p_credit_limit IS NOT NULL THEN
    UPDATE public.customer_credit_limits SET credit_limit = p_credit_limit WHERE customer_id = p_customer_id;
  END IF;
  PERFORM public.write_audit(
    v_customer.company_id, 'customer.updated', 'customer', p_customer_id::text,
    jsonb_build_object('name', v_customer.name), jsonb_build_object('name', trim(p_name))
  );
END;
$$;

DROP FUNCTION IF EXISTS public.post_sales_invoice(uuid);
DROP FUNCTION IF EXISTS public.post_debit_note(uuid);
DROP FUNCTION IF EXISTS public.update_customer(uuid, text, text, text, text, numeric);

CREATE OR REPLACE FUNCTION public.post_sales_invoice(
  p_invoice_id uuid,
  p_credit_override boolean DEFAULT false,
  p_override_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_invoice public.sales_invoices%ROWTYPE;
  v_settings public.ar_settings%ROWTYPE;
  v_journal_id uuid;
  v_number text;
  v_revenue numeric(20,4);
  v_tax numeric(20,4);
  v_line integer := 1;
BEGIN
  SELECT * INTO v_invoice FROM public.sales_invoices WHERE id = p_invoice_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'invoice not found'; END IF;
  PERFORM public.require_permission(v_invoice.company_id, 'ar.invoice.post');
  IF v_invoice.is_opening THEN RAISE EXCEPTION 'opening invoices are posted with customer opening balances'; END IF;
  IF v_invoice.status IN ('posted', 'partially_paid', 'paid', 'overdue', 'credited') OR v_invoice.journal_id IS NOT NULL THEN
    RAISE EXCEPTION 'invoice is already posted';
  END IF;
  IF v_invoice.status NOT IN ('draft', 'approved') THEN
    RAISE EXCEPTION 'only a draft or approved invoice can be posted';
  END IF;
  PERFORM public.ar_require_customer(v_invoice.company_id, v_invoice.customer_id);
  PERFORM public.recalculate_invoice(p_invoice_id);
  SELECT * INTO v_invoice FROM public.sales_invoices WHERE id = p_invoice_id;

  IF v_invoice.currency <> 'MYR' AND v_invoice.exchange_rate = 1 THEN
    RAISE EXCEPTION 'foreign currency invoice requires an exchange rate';
  END IF;

  PERFORM public.assert_customer_credit(
    v_invoice.company_id, v_invoice.customer_id, v_invoice.functional_total,
    p_credit_override, p_override_reason
  );

  v_settings := public.ar_settings_for(v_invoice.company_id);
  IF v_invoice.tax_total > 0 AND v_settings.tax_account_id IS NULL THEN
    RAISE EXCEPTION 'tax account mapping is missing';
  END IF;

  v_revenue := round(v_invoice.subtotal * v_invoice.exchange_rate, 4);
  v_tax := v_invoice.functional_total - v_revenue;
  IF v_tax < 0 THEN RAISE EXCEPTION 'functional tax amount is invalid'; END IF;

  v_number := public.next_document_number(v_invoice.company_id, 'sales_invoice', 'INV-');
  INSERT INTO public.journal_entries (
    company_id, journal_date, description, source_type, source_id, status, created_by
  ) VALUES (
    v_invoice.company_id, v_invoice.invoice_date, 'Sales invoice ' || v_number,
    'sales_invoice', v_invoice.id, 'draft', auth.uid()
  ) RETURNING id INTO v_journal_id;

  v_line := public.ar_insert_journal_line(
    v_invoice.company_id, v_journal_id, v_line, v_settings.receivable_account_id,
    'Accounts receivable', v_invoice.functional_total, 0
  );
  v_line := public.ar_insert_journal_line(
    v_invoice.company_id, v_journal_id, v_line, v_settings.revenue_account_id,
    'Sales revenue', 0, v_revenue
  );
  IF v_tax > 0 THEN
    PERFORM public.ar_insert_journal_line(
      v_invoice.company_id, v_journal_id, v_line, v_settings.tax_account_id,
      'Output tax', 0, v_tax
    );
  END IF;

  PERFORM public.post_journal_authorized(v_journal_id, 'ar.invoice.post', 'sales_invoice');

  UPDATE public.sales_invoices
  SET status = 'posted', invoice_number = v_number, journal_id = v_journal_id,
      posted_by = auth.uid(), posted_at = now(), outstanding_amount = total
  WHERE id = p_invoice_id AND status IN ('draft', 'approved');
  IF NOT FOUND THEN RAISE EXCEPTION 'invoice is already posted'; END IF;

  INSERT INTO public.sales_invoice_events (company_id, invoice_id, event_type, created_by)
  VALUES (v_invoice.company_id, p_invoice_id, 'posted', auth.uid());
  PERFORM public.write_audit(
    v_invoice.company_id, 'invoice.posted', 'sales_invoice', p_invoice_id::text, NULL,
    jsonb_build_object('invoice_number', v_number, 'journal_id', v_journal_id)
  );
  RETURN v_journal_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.post_debit_note(
  p_debit_note_id uuid,
  p_credit_override boolean DEFAULT false,
  p_override_reason text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_note public.sales_debit_notes%ROWTYPE;
  v_settings public.ar_settings%ROWTYPE;
  v_journal_id uuid;
  v_total numeric(20,4);
  v_tax numeric(20,4);
  v_functional numeric(20,4);
  v_tax_functional numeric(20,4);
  v_number text;
  v_line integer := 1;
BEGIN
  SELECT * INTO v_note FROM public.sales_debit_notes WHERE id = p_debit_note_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'debit note not found'; END IF;
  PERFORM public.require_permission(v_note.company_id, 'ar.debit_note.post');
  IF v_note.status <> 'draft' THEN RAISE EXCEPTION 'debit note is already posted'; END IF;
  SELECT COALESCE(sum(amount), 0), COALESCE(sum(tax_amount), 0) INTO v_total, v_tax
  FROM public.sales_debit_note_lines WHERE debit_note_id = p_debit_note_id;
  IF v_total <= 0 OR v_tax < 0 OR v_tax > v_total THEN
    RAISE EXCEPTION 'debit note amounts are invalid';
  END IF;
  v_functional := round(v_total * v_note.exchange_rate, 4);
  PERFORM public.assert_customer_credit(
    v_note.company_id, v_note.customer_id, v_functional, p_credit_override, p_override_reason
  );
  v_settings := public.ar_settings_for(v_note.company_id);
  IF v_tax > 0 AND v_settings.tax_account_id IS NULL THEN
    RAISE EXCEPTION 'tax account mapping is missing';
  END IF;
  v_tax_functional := round(v_tax * v_note.exchange_rate, 4);
  v_number := public.next_document_number(v_note.company_id, 'sales_debit_note', 'DN-');
  INSERT INTO public.journal_entries (company_id, journal_date, description, source_type, source_id, status, created_by)
  VALUES (v_note.company_id, v_note.debit_date, 'Debit note ' || v_number, 'sales_debit_note', v_note.id, 'draft', auth.uid())
  RETURNING id INTO v_journal_id;
  v_line := public.ar_insert_journal_line(v_note.company_id, v_journal_id, v_line, v_settings.receivable_account_id, 'Accounts receivable', v_functional, 0);
  v_line := public.ar_insert_journal_line(v_note.company_id, v_journal_id, v_line, v_settings.revenue_account_id, 'Additional charge', 0, v_functional - v_tax_functional);
  IF v_tax_functional > 0 THEN
    PERFORM public.ar_insert_journal_line(v_note.company_id, v_journal_id, v_line, v_settings.tax_account_id, 'Output tax', 0, v_tax_functional);
  END IF;
  PERFORM public.post_journal_authorized(v_journal_id, 'ar.debit_note.post', 'sales_debit_note');
  UPDATE public.sales_debit_notes
  SET status = 'posted', debit_note_number = v_number, total = v_total, tax_total = v_tax,
      outstanding_amount = v_total, journal_id = v_journal_id
  WHERE id = p_debit_note_id AND status = 'draft';
  IF v_note.invoice_id IS NOT NULL THEN
    UPDATE public.sales_invoices
    SET outstanding_amount = outstanding_amount + v_total,
        status = CASE WHEN status = 'paid' THEN 'partially_paid' ELSE status END
    WHERE id = v_note.invoice_id;
    INSERT INTO public.sales_invoice_adjustments (company_id, invoice_id, adjustment_type, source_id, amount)
    VALUES (v_note.company_id, v_note.invoice_id, 'debit_note', v_note.id, v_total);
  END IF;
  RETURN v_journal_id;
END;
$$;

ALTER TABLE public.customer_credit_limit_conversions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.customer_credit_limit_conversions FROM PUBLIC, anon;
GRANT SELECT ON public.customer_credit_limit_conversions TO authenticated;
CREATE POLICY customer_credit_limit_conversions_select ON public.customer_credit_limit_conversions
  FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'audit.read'));

ALTER TABLE public.sales_order_fulfilments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sales_order_fulfilment_lines ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.sales_order_fulfilments FROM PUBLIC, anon;
REVOKE ALL ON public.sales_order_fulfilment_lines FROM PUBLIC, anon;
GRANT SELECT ON public.sales_order_fulfilments TO authenticated;
GRANT SELECT ON public.sales_order_fulfilment_lines TO authenticated;

CREATE POLICY sales_order_fulfilments_select ON public.sales_order_fulfilments
  FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.order.create') OR public.has_permission(company_id, 'ar.invoice.create'));
CREATE POLICY sales_order_fulfilment_lines_select ON public.sales_order_fulfilment_lines
  FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.order.create') OR public.has_permission(company_id, 'ar.invoice.create'));

REVOKE ALL ON FUNCTION public.refresh_sales_order_fulfilment(uuid) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ar_credit_exposure(uuid) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.assert_customer_credit(uuid, uuid, numeric, boolean, text) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.post_sales_invoice(uuid, boolean, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.post_debit_note(uuid, boolean, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.update_customer(uuid, text, text, text, text, numeric, boolean) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.fulfil_sales_order(uuid, date, jsonb, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.reverse_sales_order_fulfilment(uuid, text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.post_sales_invoice(uuid, boolean, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.post_debit_note(uuid, boolean, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_customer(uuid, text, text, text, text, numeric, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_customer(uuid, text, text, text, text, text, text, text, text, text, text, uuid, uuid, numeric) TO authenticated;
GRANT EXECUTE ON FUNCTION public.fulfil_sales_order(uuid, date, jsonb, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.fulfil_sales_order_line(uuid, numeric) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reverse_sales_order_fulfilment(uuid, text) TO authenticated;

INSERT INTO public.schema_migrations (version)
VALUES ('202612230012_phase2_1_ar_hardening')
ON CONFLICT (version) DO NOTHING;
