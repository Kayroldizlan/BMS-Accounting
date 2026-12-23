-- Phase 2 AR business functions.
-- Journal posting reuses public.post_journal_authorized. No second posting engine.

CREATE OR REPLACE FUNCTION public.ar_customer_in_company(p_company_id uuid, p_customer_id uuid)
RETURNS public.customers
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_customer public.customers%ROWTYPE;
BEGIN
  SELECT * INTO v_customer FROM public.customers WHERE id = p_customer_id;
  IF NOT FOUND OR v_customer.company_id <> p_company_id THEN
    RAISE EXCEPTION 'customer does not belong to this company';
  END IF;
  RETURN v_customer;
END;
$$;

CREATE OR REPLACE FUNCTION public.ar_require_customer(p_company_id uuid, p_customer_id uuid)
RETURNS public.customers
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_customer public.customers%ROWTYPE;
BEGIN
  v_customer := public.ar_customer_in_company(p_company_id, p_customer_id);
  IF v_customer.status <> 'active' THEN
    RAISE EXCEPTION 'customer is not active';
  END IF;
  RETURN v_customer;
END;
$$;

CREATE OR REPLACE FUNCTION public.ar_line_amounts(
  p_quantity numeric,
  p_unit_price numeric,
  p_discount numeric,
  p_tax_rate numeric,
  p_price_mode text,
  OUT line_net numeric,
  OUT tax_amount numeric,
  OUT line_total numeric
)
LANGUAGE plpgsql
IMMUTABLE
SET search_path = public, pg_temp
AS $$
DECLARE
  v_gross numeric(20,4);
BEGIN
  IF p_quantity <= 0 OR p_unit_price < 0 OR p_discount < 0 OR p_tax_rate < 0 THEN
    RAISE EXCEPTION 'line quantity, price, discount, or tax rate is invalid';
  END IF;
  v_gross := round(p_quantity * p_unit_price, 4) - round(p_discount, 4);
  IF v_gross < 0 THEN
    RAISE EXCEPTION 'discount cannot exceed the line amount';
  END IF;
  IF p_price_mode = 'inclusive' THEN
    line_total := v_gross;
    IF p_tax_rate = 0 THEN
      line_net := v_gross;
      tax_amount := 0;
    ELSE
      line_net := round(v_gross / (1 + p_tax_rate), 4);
      tax_amount := line_total - line_net;
    END IF;
  ELSIF p_price_mode = 'exclusive' THEN
    line_net := v_gross;
    tax_amount := round(line_net * p_tax_rate, 4);
    line_total := line_net + tax_amount;
  ELSE
    RAISE EXCEPTION 'price mode must be exclusive or inclusive';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.ar_tax_rate(p_company_id uuid, p_tax_code_id uuid)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_rate numeric(9,6);
  v_active boolean;
  v_company uuid;
BEGIN
  IF p_tax_code_id IS NULL THEN
    RETURN 0;
  END IF;
  SELECT company_id, rate, is_active INTO v_company, v_rate, v_active
  FROM public.tax_codes WHERE id = p_tax_code_id;
  IF NOT FOUND OR v_company <> p_company_id OR NOT v_active THEN
    RAISE EXCEPTION 'tax code is not available for this company';
  END IF;
  RETURN v_rate;
END;
$$;

CREATE OR REPLACE FUNCTION public.ar_settings_for(p_company_id uuid)
RETURNS public.ar_settings
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_settings public.ar_settings%ROWTYPE;
BEGIN
  SELECT * INTO v_settings FROM public.ar_settings WHERE company_id = p_company_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'AR account mapping is missing';
  END IF;
  IF EXISTS (
    SELECT 1
    FROM public.chart_of_accounts a
    WHERE a.id IN (
      v_settings.receivable_account_id,
      v_settings.revenue_account_id,
      v_settings.bank_account_id,
      v_settings.advances_account_id,
      v_settings.opening_equity_account_id
    )
      AND (a.company_id <> p_company_id OR NOT a.is_active OR NOT a.is_postable)
  ) THEN
    RAISE EXCEPTION 'AR account mapping is invalid';
  END IF;
  RETURN v_settings;
END;
$$;

CREATE OR REPLACE FUNCTION public.ar_insert_journal_line(
  p_company_id uuid,
  p_journal_id uuid,
  p_line integer,
  p_account_id uuid,
  p_description text,
  p_debit numeric,
  p_credit numeric
)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF p_debit = 0 AND p_credit = 0 THEN
    RETURN p_line;
  END IF;
  INSERT INTO public.journal_lines (
    company_id, journal_id, line_number, account_id, description, debit, credit
  ) VALUES (
    p_company_id, p_journal_id, p_line, p_account_id, p_description, p_debit, p_credit
  );
  RETURN p_line + 1;
END;
$$;

CREATE OR REPLACE FUNCTION public.recalculate_quotation(p_quotation_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_quote public.sales_quotations%ROWTYPE;
  v_line record;
  v_amounts record;
  v_net numeric(20,4) := 0;
  v_tax numeric(20,4) := 0;
  v_total numeric(20,4) := 0;
  v_share numeric(20,4);
  v_left numeric(20,4);
  v_count integer;
  v_seen integer := 0;
BEGIN
  SELECT * INTO v_quote FROM public.sales_quotations WHERE id = p_quotation_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'quotation not found'; END IF;
  PERFORM public.require_permission(v_quote.company_id, 'ar.quotation.create');
  IF v_quote.status <> 'draft' THEN
    RAISE EXCEPTION 'only a draft quotation can be recalculated';
  END IF;

  SELECT count(*) INTO v_count FROM public.sales_quotation_lines WHERE quotation_id = p_quotation_id;
  IF v_count = 0 THEN RAISE EXCEPTION 'quotation requires at least one line'; END IF;

  FOR v_line IN SELECT * FROM public.sales_quotation_lines WHERE quotation_id = p_quotation_id LOOP
    v_amounts := public.ar_line_amounts(
      v_line.quantity, v_line.unit_price, v_line.discount_amount,
      public.ar_tax_rate(v_quote.company_id, v_line.tax_code_id), v_quote.price_mode
    );
    v_net := v_net + v_amounts.line_net;
  END LOOP;
  IF v_quote.document_discount > v_net AND v_quote.price_mode = 'exclusive' THEN
    RAISE EXCEPTION 'document discount exceeds quotation subtotal';
  END IF;

  v_left := v_quote.document_discount;
  FOR v_line IN
    SELECT * FROM public.sales_quotation_lines WHERE quotation_id = p_quotation_id ORDER BY line_number
  LOOP
    v_seen := v_seen + 1;
    v_amounts := public.ar_line_amounts(
      v_line.quantity, v_line.unit_price, v_line.discount_amount,
      public.ar_tax_rate(v_quote.company_id, v_line.tax_code_id), v_quote.price_mode
    );
    v_share := 0;
    IF v_quote.document_discount > 0 AND v_net > 0 THEN
      IF v_seen = v_count THEN
        v_share := v_left;
      ELSE
        v_share := round(v_quote.document_discount * v_amounts.line_net / v_net, 4);
        IF v_share > v_left THEN v_share := v_left; END IF;
      END IF;
      v_left := v_left - v_share;
    END IF;
    v_amounts := public.ar_line_amounts(
      v_line.quantity, v_line.unit_price, v_line.discount_amount + v_share,
      public.ar_tax_rate(v_quote.company_id, v_line.tax_code_id), v_quote.price_mode
    );
    UPDATE public.sales_quotation_lines
    SET tax_rate = public.ar_tax_rate(v_quote.company_id, v_line.tax_code_id),
        line_net = v_amounts.line_net,
        tax_amount = v_amounts.tax_amount,
        line_total = v_amounts.line_total
    WHERE id = v_line.id;
    v_tax := v_tax + v_amounts.tax_amount;
    v_total := v_total + v_amounts.line_total;
  END LOOP;

  UPDATE public.sales_quotations
  SET subtotal = v_total - v_tax, tax_total = v_tax, total = v_total
  WHERE id = p_quotation_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.recalculate_invoice(p_invoice_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_invoice public.sales_invoices%ROWTYPE;
  v_line record;
  v_amounts record;
  v_net numeric(20,4) := 0;
  v_tax numeric(20,4) := 0;
  v_total numeric(20,4) := 0;
  v_share numeric(20,4);
  v_left numeric(20,4);
  v_count integer;
  v_seen integer := 0;
BEGIN
  SELECT * INTO v_invoice FROM public.sales_invoices WHERE id = p_invoice_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'invoice not found'; END IF;
  IF NOT public.has_permission(v_invoice.company_id, 'ar.invoice.create')
     AND NOT public.has_permission(v_invoice.company_id, 'ar.invoice.post') THEN
    RAISE EXCEPTION 'permission denied: ar.invoice.create';
  END IF;
  IF v_invoice.status NOT IN ('draft', 'approved') THEN
    RAISE EXCEPTION 'posted invoices cannot be recalculated';
  END IF;

  SELECT count(*) INTO v_count FROM public.sales_invoice_lines WHERE invoice_id = p_invoice_id;
  IF v_count = 0 THEN RAISE EXCEPTION 'invoice requires at least one line'; END IF;

  FOR v_line IN SELECT * FROM public.sales_invoice_lines WHERE invoice_id = p_invoice_id LOOP
    v_amounts := public.ar_line_amounts(
      v_line.quantity, v_line.unit_price, v_line.discount_amount,
      public.ar_tax_rate(v_invoice.company_id, v_line.tax_code_id), v_invoice.price_mode
    );
    v_net := v_net + v_amounts.line_net;
  END LOOP;

  v_left := v_invoice.document_discount;
  FOR v_line IN
    SELECT * FROM public.sales_invoice_lines WHERE invoice_id = p_invoice_id ORDER BY line_number
  LOOP
    v_seen := v_seen + 1;
    v_amounts := public.ar_line_amounts(
      v_line.quantity, v_line.unit_price, v_line.discount_amount,
      public.ar_tax_rate(v_invoice.company_id, v_line.tax_code_id), v_invoice.price_mode
    );
    v_share := 0;
    IF v_invoice.document_discount > 0 AND v_net > 0 THEN
      IF v_seen = v_count THEN
        v_share := v_left;
      ELSE
        v_share := round(v_invoice.document_discount * v_amounts.line_net / v_net, 4);
        IF v_share > v_left THEN v_share := v_left; END IF;
      END IF;
      v_left := v_left - v_share;
    END IF;
    v_amounts := public.ar_line_amounts(
      v_line.quantity, v_line.unit_price, v_line.discount_amount + v_share,
      public.ar_tax_rate(v_invoice.company_id, v_line.tax_code_id), v_invoice.price_mode
    );
    UPDATE public.sales_invoice_lines
    SET tax_rate = public.ar_tax_rate(v_invoice.company_id, v_line.tax_code_id),
        line_net = v_amounts.line_net,
        tax_amount = v_amounts.tax_amount,
        line_total = v_amounts.line_total
    WHERE id = v_line.id;
    v_tax := v_tax + v_amounts.tax_amount;
    v_total := v_total + v_amounts.line_total;
  END LOOP;

  IF v_total <= 0 THEN RAISE EXCEPTION 'invoice total must be greater than zero'; END IF;

  UPDATE public.sales_invoices
  SET subtotal = v_total - v_tax,
      tax_total = v_tax,
      total = v_total,
      functional_total = round(v_total * exchange_rate, 4),
      outstanding_amount = v_total
  WHERE id = p_invoice_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.configure_ar_settings(
  p_company_id uuid,
  p_receivable uuid,
  p_revenue uuid,
  p_bank uuid,
  p_advances uuid,
  p_opening_equity uuid,
  p_tax uuid DEFAULT NULL,
  p_cash uuid DEFAULT NULL,
  p_fx_gain uuid DEFAULT NULL,
  p_fx_loss uuid DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  PERFORM public.require_permission(p_company_id, 'settings.manage');
  INSERT INTO public.ar_settings (
    company_id, receivable_account_id, revenue_account_id, tax_account_id,
    bank_account_id, cash_account_id, advances_account_id,
    fx_gain_account_id, fx_loss_account_id, opening_equity_account_id
  ) VALUES (
    p_company_id, p_receivable, p_revenue, p_tax, p_bank, p_cash, p_advances,
    p_fx_gain, p_fx_loss, p_opening_equity
  )
  ON CONFLICT (company_id) DO UPDATE SET
    receivable_account_id = EXCLUDED.receivable_account_id,
    revenue_account_id = EXCLUDED.revenue_account_id,
    tax_account_id = EXCLUDED.tax_account_id,
    bank_account_id = EXCLUDED.bank_account_id,
    cash_account_id = EXCLUDED.cash_account_id,
    advances_account_id = EXCLUDED.advances_account_id,
    fx_gain_account_id = EXCLUDED.fx_gain_account_id,
    fx_loss_account_id = EXCLUDED.fx_loss_account_id,
    opening_equity_account_id = EXCLUDED.opening_equity_account_id;
  PERFORM public.ar_settings_for(p_company_id);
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
  p_credit_limit numeric DEFAULT 0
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
  VALUES (v_id, p_company_id, COALESCE(p_credit_limit, 0));
  INSERT INTO public.customer_payment_terms (customer_id, company_id, payment_term_id, days)
  VALUES (v_id, p_company_id, p_payment_term_id, v_days);

  PERFORM public.write_audit(
    p_company_id, 'customer.created', 'customer', v_id::text, NULL,
    jsonb_build_object('code', trim(p_code), 'name', trim(p_name))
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
  p_credit_limit numeric DEFAULT NULL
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
  UPDATE public.customers
  SET name = trim(p_name), email = p_email, phone = p_phone, tin = p_tin,
      updated_by = auth.uid(), updated_at = now()
  WHERE id = p_customer_id;
  IF p_credit_limit IS NOT NULL THEN
    UPDATE public.customer_credit_limits SET credit_limit = p_credit_limit WHERE customer_id = p_customer_id;
  END IF;
  PERFORM public.write_audit(
    v_customer.company_id, 'customer.updated', 'customer', p_customer_id::text,
    jsonb_build_object('name', v_customer.name), jsonb_build_object('name', trim(p_name))
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.set_customer_status(p_customer_id uuid, p_status text)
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
  IF p_status NOT IN ('active', 'suspended', 'inactive') THEN
    RAISE EXCEPTION 'invalid customer status';
  END IF;
  UPDATE public.customers
  SET status = p_status, updated_by = auth.uid(), updated_at = now()
  WHERE id = p_customer_id;
  PERFORM public.write_audit(
    v_customer.company_id, 'customer.status', 'customer', p_customer_id::text,
    jsonb_build_object('status', v_customer.status), jsonb_build_object('status', p_status)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.upsert_customer_address(
  p_customer_id uuid,
  p_address_type text,
  p_line1 text,
  p_city text,
  p_state text,
  p_postcode text,
  p_country text DEFAULT 'MY',
  p_line2 text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_customer public.customers%ROWTYPE;
  v_id uuid;
BEGIN
  SELECT * INTO v_customer FROM public.customers WHERE id = p_customer_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'customer not found'; END IF;
  PERFORM public.require_permission(v_customer.company_id, 'ar.customer.update');
  INSERT INTO public.customer_addresses (
    company_id, customer_id, address_type, line1, line2, city, state, postcode, country
  ) VALUES (
    v_customer.company_id, p_customer_id, p_address_type, p_line1, p_line2, p_city, p_state, p_postcode, p_country
  )
  ON CONFLICT (customer_id, address_type) DO UPDATE SET
    line1 = EXCLUDED.line1, line2 = EXCLUDED.line2, city = EXCLUDED.city,
    state = EXCLUDED.state, postcode = EXCLUDED.postcode, country = EXCLUDED.country
  RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_customer_contact(
  p_customer_id uuid,
  p_name text,
  p_email text DEFAULT NULL,
  p_phone text DEFAULT NULL,
  p_is_primary boolean DEFAULT false
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_customer public.customers%ROWTYPE;
  v_id uuid;
BEGIN
  SELECT * INTO v_customer FROM public.customers WHERE id = p_customer_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'customer not found'; END IF;
  PERFORM public.require_permission(v_customer.company_id, 'ar.customer.update');
  INSERT INTO public.customer_contacts (company_id, customer_id, name, email, phone, is_primary)
  VALUES (v_customer.company_id, p_customer_id, p_name, p_email, p_phone, p_is_primary)
  RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_sales_quotation(
  p_company_id uuid,
  p_customer_id uuid,
  p_quotation_date date,
  p_expiry_date date,
  p_price_mode text,
  p_document_discount numeric,
  p_lines jsonb,
  p_terms text DEFAULT '',
  p_internal_notes text DEFAULT ''
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid;
  v_line jsonb;
  v_number integer := 0;
BEGIN
  PERFORM public.require_permission(p_company_id, 'ar.quotation.create');
  PERFORM public.ar_require_customer(p_company_id, p_customer_id);
  IF p_expiry_date < p_quotation_date THEN
    RAISE EXCEPTION 'quotation expiry cannot be before the quotation date';
  END IF;
  IF jsonb_typeof(p_lines) <> 'array' OR jsonb_array_length(p_lines) < 1 THEN
    RAISE EXCEPTION 'quotation requires at least one line';
  END IF;

  INSERT INTO public.sales_quotations (
    company_id, customer_id, quotation_number, quotation_date, expiry_date,
    price_mode, document_discount, terms, internal_notes, created_by
  ) VALUES (
    p_company_id, p_customer_id,
    public.next_document_number(p_company_id, 'sales_quotation', 'QT-'),
    p_quotation_date, p_expiry_date, p_price_mode, COALESCE(p_document_discount, 0),
    COALESCE(p_terms, ''), COALESCE(p_internal_notes, ''), auth.uid()
  ) RETURNING id INTO v_id;

  FOR v_line IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
    v_number := v_number + 1;
    INSERT INTO public.sales_quotation_lines (
      company_id, quotation_id, line_number, description, quantity, unit_price, discount_amount, tax_code_id
    ) VALUES (
      p_company_id, v_id, v_number, v_line ->> 'description',
      (v_line ->> 'quantity')::numeric, (v_line ->> 'unit_price')::numeric,
      COALESCE((v_line ->> 'discount_amount')::numeric, 0),
      NULLIF(v_line ->> 'tax_code_id', '')::uuid
    );
  END LOOP;

  PERFORM public.recalculate_quotation(v_id);
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.send_quotation(p_quotation_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_quote public.sales_quotations%ROWTYPE;
BEGIN
  SELECT * INTO v_quote FROM public.sales_quotations WHERE id = p_quotation_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'quotation not found'; END IF;
  PERFORM public.require_permission(v_quote.company_id, 'ar.quotation.create');
  IF v_quote.status <> 'draft' THEN RAISE EXCEPTION 'only a draft quotation can be sent'; END IF;
  IF v_quote.expiry_date < CURRENT_DATE THEN
    UPDATE public.sales_quotations SET status = 'expired' WHERE id = p_quotation_id;
    RAISE EXCEPTION 'quotation has expired';
  END IF;
  UPDATE public.sales_quotations SET status = 'sent' WHERE id = p_quotation_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.accept_quotation(p_quotation_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_quote public.sales_quotations%ROWTYPE;
BEGIN
  SELECT * INTO v_quote FROM public.sales_quotations WHERE id = p_quotation_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'quotation not found'; END IF;
  PERFORM public.require_permission(v_quote.company_id, 'ar.quotation.approve');
  IF v_quote.expiry_date < CURRENT_DATE THEN
    UPDATE public.sales_quotations SET status = 'expired' WHERE id = p_quotation_id;
    RAISE EXCEPTION 'quotation has expired';
  END IF;
  IF v_quote.status NOT IN ('draft', 'sent') THEN
    RAISE EXCEPTION 'quotation cannot be accepted';
  END IF;
  UPDATE public.sales_quotations SET status = 'accepted' WHERE id = p_quotation_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.revise_quotation(p_quotation_id uuid, p_lines jsonb, p_expiry_date date)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_quote public.sales_quotations%ROWTYPE;
  v_line jsonb;
  v_number integer := 0;
BEGIN
  SELECT * INTO v_quote FROM public.sales_quotations WHERE id = p_quotation_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'quotation not found'; END IF;
  PERFORM public.require_permission(v_quote.company_id, 'ar.quotation.create');
  IF v_quote.status NOT IN ('draft', 'sent') THEN
    RAISE EXCEPTION 'only a draft or sent quotation can be revised';
  END IF;
  INSERT INTO public.sales_quotation_revisions (company_id, quotation_id, revision, snapshot)
  VALUES (
    v_quote.company_id, v_quote.id, v_quote.revision,
    jsonb_build_object(
      'header', to_jsonb(v_quote),
      'lines', (SELECT COALESCE(jsonb_agg(to_jsonb(l)), '[]'::jsonb) FROM public.sales_quotation_lines l WHERE l.quotation_id = v_quote.id)
    )
  );
  DELETE FROM public.sales_quotation_lines WHERE quotation_id = p_quotation_id;
  UPDATE public.sales_quotations
  SET status = 'draft', revision = revision + 1, expiry_date = p_expiry_date
  WHERE id = p_quotation_id;
  FOR v_line IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
    v_number := v_number + 1;
    INSERT INTO public.sales_quotation_lines (
      company_id, quotation_id, line_number, description, quantity, unit_price, discount_amount, tax_code_id
    ) VALUES (
      v_quote.company_id, p_quotation_id, v_number, v_line ->> 'description',
      (v_line ->> 'quantity')::numeric, (v_line ->> 'unit_price')::numeric,
      COALESCE((v_line ->> 'discount_amount')::numeric, 0),
      NULLIF(v_line ->> 'tax_code_id', '')::uuid
    );
  END LOOP;
  PERFORM public.recalculate_quotation(p_quotation_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.convert_quotation_to_order(p_quotation_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_quote public.sales_quotations%ROWTYPE;
  v_order_id uuid;
BEGIN
  SELECT * INTO v_quote FROM public.sales_quotations WHERE id = p_quotation_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'quotation not found'; END IF;
  PERFORM public.require_permission(v_quote.company_id, 'ar.quotation.approve');
  IF v_quote.status <> 'accepted' THEN RAISE EXCEPTION 'only an accepted quotation can be converted'; END IF;
  IF v_quote.converted_order_id IS NOT NULL THEN RAISE EXCEPTION 'quotation is already converted'; END IF;
  PERFORM public.ar_require_customer(v_quote.company_id, v_quote.customer_id);

  INSERT INTO public.sales_orders (company_id, customer_id, order_number, order_date, quotation_id, created_by)
  VALUES (
    v_quote.company_id, v_quote.customer_id,
    public.next_document_number(v_quote.company_id, 'sales_order', 'SO-'),
    CURRENT_DATE, v_quote.id, auth.uid()
  ) RETURNING id INTO v_order_id;

  INSERT INTO public.sales_order_lines (
    company_id, order_id, line_number, description, quantity, unit_price, discount_amount, tax_code_id
  )
  SELECT company_id, v_order_id, line_number, description, quantity, unit_price, discount_amount, tax_code_id
  FROM public.sales_quotation_lines WHERE quotation_id = p_quotation_id;

  UPDATE public.sales_quotations SET converted_order_id = v_order_id WHERE id = p_quotation_id;
  RETURN v_order_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_sales_order(
  p_company_id uuid,
  p_customer_id uuid,
  p_order_date date,
  p_lines jsonb
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid;
  v_line jsonb;
  v_number integer := 0;
BEGIN
  PERFORM public.require_permission(p_company_id, 'ar.order.create');
  PERFORM public.ar_require_customer(p_company_id, p_customer_id);
  IF jsonb_typeof(p_lines) <> 'array' OR jsonb_array_length(p_lines) < 1 THEN
    RAISE EXCEPTION 'sales order requires at least one line';
  END IF;
  INSERT INTO public.sales_orders (company_id, customer_id, order_number, order_date, created_by)
  VALUES (
    p_company_id, p_customer_id, public.next_document_number(p_company_id, 'sales_order', 'SO-'),
    p_order_date, auth.uid()
  ) RETURNING id INTO v_id;
  FOR v_line IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
    v_number := v_number + 1;
    INSERT INTO public.sales_order_lines (
      company_id, order_id, line_number, description, quantity, unit_price, discount_amount, tax_code_id
    ) VALUES (
      p_company_id, v_id, v_number, v_line ->> 'description',
      (v_line ->> 'quantity')::numeric, (v_line ->> 'unit_price')::numeric,
      COALESCE((v_line ->> 'discount_amount')::numeric, 0),
      NULLIF(v_line ->> 'tax_code_id', '')::uuid
    );
  END LOOP;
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
  v_line public.sales_order_lines%ROWTYPE;
  v_order public.sales_orders%ROWTYPE;
BEGIN
  SELECT * INTO v_line FROM public.sales_order_lines WHERE id = p_order_line_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'order line not found'; END IF;
  SELECT * INTO v_order FROM public.sales_orders WHERE id = v_line.order_id FOR UPDATE;
  PERFORM public.require_permission(v_order.company_id, 'ar.order.create');
  IF v_order.status <> 'open' THEN RAISE EXCEPTION 'sales order is not open'; END IF;
  IF p_quantity <= 0 OR v_line.fulfilled_quantity + p_quantity > v_line.quantity THEN
    RAISE EXCEPTION 'fulfilment exceeds the ordered quantity';
  END IF;
  UPDATE public.sales_order_lines
  SET fulfilled_quantity = fulfilled_quantity + p_quantity
  WHERE id = p_order_line_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.cancel_sales_order(p_order_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_order public.sales_orders%ROWTYPE;
BEGIN
  SELECT * INTO v_order FROM public.sales_orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'sales order not found'; END IF;
  PERFORM public.require_permission(v_order.company_id, 'ar.order.create');
  IF v_order.status <> 'open' THEN RAISE EXCEPTION 'sales order is not open'; END IF;
  IF EXISTS (
    SELECT 1 FROM public.sales_order_lines
    WHERE order_id = p_order_id AND (invoiced_quantity > 0 OR fulfilled_quantity > 0)
  ) THEN
    RAISE EXCEPTION 'a fulfilled or invoiced sales order cannot be cancelled';
  END IF;
  UPDATE public.sales_orders SET status = 'cancelled' WHERE id = p_order_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_sales_invoice(
  p_company_id uuid,
  p_customer_id uuid,
  p_invoice_date date,
  p_due_date date,
  p_currency text,
  p_exchange_rate numeric,
  p_price_mode text,
  p_document_discount numeric,
  p_lines jsonb
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid;
  v_line jsonb;
  v_number integer := 0;
  v_customer public.customers%ROWTYPE;
BEGIN
  PERFORM public.require_permission(p_company_id, 'ar.invoice.create');
  v_customer := public.ar_require_customer(p_company_id, p_customer_id);
  IF p_due_date < p_invoice_date THEN RAISE EXCEPTION 'due date cannot be before the invoice date'; END IF;
  IF p_currency <> 'MYR' AND COALESCE(p_exchange_rate, 1) = 1 THEN
    RAISE EXCEPTION 'foreign currency invoice requires an exchange rate';
  END IF;
  IF p_currency = 'MYR' AND COALESCE(p_exchange_rate, 1) <> 1 THEN
    RAISE EXCEPTION 'MYR invoice exchange rate must be 1';
  END IF;
  IF jsonb_typeof(p_lines) <> 'array' OR jsonb_array_length(p_lines) < 1 THEN
    RAISE EXCEPTION 'invoice requires at least one line';
  END IF;

  INSERT INTO public.sales_invoices (
    company_id, customer_id, invoice_date, due_date, currency, exchange_rate,
    price_mode, document_discount, created_by
  ) VALUES (
    p_company_id, p_customer_id, p_invoice_date, p_due_date, p_currency,
    COALESCE(p_exchange_rate, 1), p_price_mode, COALESCE(p_document_discount, 0), auth.uid()
  ) RETURNING id INTO v_id;

  FOR v_line IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
    v_number := v_number + 1;
    INSERT INTO public.sales_invoice_lines (
      company_id, invoice_id, line_number, description, quantity, unit_price,
      discount_amount, tax_code_id, classification_code
    ) VALUES (
      p_company_id, v_id, v_number, v_line ->> 'description',
      (v_line ->> 'quantity')::numeric, (v_line ->> 'unit_price')::numeric,
      COALESCE((v_line ->> 'discount_amount')::numeric, 0),
      NULLIF(v_line ->> 'tax_code_id', '')::uuid,
      NULLIF(v_line ->> 'classification_code', '')
    );
  END LOOP;

  PERFORM public.recalculate_invoice(v_id);
  INSERT INTO public.sales_invoice_events (company_id, invoice_id, event_type, created_by)
  VALUES (p_company_id, v_id, 'created', auth.uid());
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_invoice_from_order(p_order_id uuid, p_invoice_date date, p_quantities jsonb)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_order public.sales_orders%ROWTYPE;
  v_invoice_id uuid;
  v_item jsonb;
  v_line public.sales_order_lines%ROWTYPE;
  v_qty numeric(20,4);
  v_customer public.customers%ROWTYPE;
  v_days integer := 0;
  v_line_number integer := 0;
BEGIN
  SELECT * INTO v_order FROM public.sales_orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'sales order not found'; END IF;
  PERFORM public.require_permission(v_order.company_id, 'ar.invoice.create');
  IF v_order.status <> 'open' THEN RAISE EXCEPTION 'sales order is not open'; END IF;
  v_customer := public.ar_require_customer(v_order.company_id, v_order.customer_id);
  SELECT days INTO v_days FROM public.customer_payment_terms WHERE customer_id = v_customer.id;
  v_days := COALESCE(v_days, 0);

  INSERT INTO public.sales_invoices (
    company_id, customer_id, sales_order_id, invoice_date, due_date, currency, created_by
  ) VALUES (
    v_order.company_id, v_order.customer_id, v_order.id, p_invoice_date, p_invoice_date + v_days,
    v_customer.currency, auth.uid()
  ) RETURNING id INTO v_invoice_id;

  FOR v_item IN SELECT value FROM jsonb_array_elements(p_quantities) LOOP
    SELECT * INTO v_line FROM public.sales_order_lines
    WHERE id = (v_item ->> 'order_line_id')::uuid FOR UPDATE;
    IF NOT FOUND OR v_line.order_id <> p_order_id OR v_line.company_id <> v_order.company_id THEN
      RAISE EXCEPTION 'order line does not belong to this order';
    END IF;
    v_qty := (v_item ->> 'quantity')::numeric(20,4);
    IF v_qty <= 0 OR v_line.invoiced_quantity + v_qty > v_line.quantity THEN
      RAISE EXCEPTION 'invoice quantity exceeds the order quantity';
    END IF;
    v_line_number := v_line_number + 1;
    INSERT INTO public.sales_invoice_lines (
      company_id, invoice_id, sales_order_line_id, line_number, description, quantity,
      unit_price, discount_amount, tax_code_id
    ) VALUES (
      v_order.company_id, v_invoice_id, v_line.id, v_line_number, v_line.description, v_qty,
      v_line.unit_price,
      CASE WHEN v_line.quantity = 0 THEN 0 ELSE round(v_line.discount_amount * v_qty / v_line.quantity, 4) END,
      v_line.tax_code_id
    );
    UPDATE public.sales_order_lines SET invoiced_quantity = invoiced_quantity + v_qty WHERE id = v_line.id;
  END LOOP;

  PERFORM public.recalculate_invoice(v_invoice_id);
  RETURN v_invoice_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.approve_sales_invoice(p_invoice_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_invoice public.sales_invoices%ROWTYPE;
BEGIN
  SELECT * INTO v_invoice FROM public.sales_invoices WHERE id = p_invoice_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'invoice not found'; END IF;
  PERFORM public.require_permission(v_invoice.company_id, 'ar.invoice.approve');
  IF v_invoice.status <> 'draft' THEN RAISE EXCEPTION 'only a draft invoice can be approved'; END IF;
  UPDATE public.sales_invoices SET status = 'approved' WHERE id = p_invoice_id;
  INSERT INTO public.sales_invoice_events (company_id, invoice_id, event_type, created_by)
  VALUES (v_invoice.company_id, p_invoice_id, 'approved', auth.uid());
END;
$$;

CREATE OR REPLACE FUNCTION public.post_sales_invoice(p_invoice_id uuid)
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
  v_limit numeric(20,4);
  v_exposure numeric(20,4);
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

  SELECT credit_limit INTO v_limit FROM public.customer_credit_limits WHERE customer_id = v_invoice.customer_id;
  IF COALESCE(v_limit, 0) > 0 THEN
    SELECT COALESCE(sum(round(outstanding_amount * exchange_rate, 4)), 0) INTO v_exposure
    FROM public.sales_invoices
    WHERE customer_id = v_invoice.customer_id
      AND status IN ('posted', 'partially_paid', 'overdue')
      AND outstanding_amount > 0;
    IF v_exposure + v_invoice.functional_total > v_limit THEN
      RAISE EXCEPTION 'invoice exceeds the customer credit limit';
    END IF;
  END IF;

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

CREATE OR REPLACE FUNCTION public.cancel_sales_invoice(p_invoice_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_invoice public.sales_invoices%ROWTYPE;
  v_line record;
BEGIN
  SELECT * INTO v_invoice FROM public.sales_invoices WHERE id = p_invoice_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'invoice not found'; END IF;
  PERFORM public.require_permission(v_invoice.company_id, 'ar.invoice.cancel');
  IF v_invoice.status NOT IN ('draft', 'approved') THEN
    RAISE EXCEPTION 'posted invoices cannot be cancelled; use a credit note';
  END IF;
  FOR v_line IN
    SELECT sales_order_line_id, quantity FROM public.sales_invoice_lines
    WHERE invoice_id = p_invoice_id AND sales_order_line_id IS NOT NULL
  LOOP
    UPDATE public.sales_order_lines
    SET invoiced_quantity = invoiced_quantity - v_line.quantity
    WHERE id = v_line.sales_order_line_id;
  END LOOP;
  UPDATE public.sales_invoices SET status = 'cancelled', outstanding_amount = 0 WHERE id = p_invoice_id;
  INSERT INTO public.sales_invoice_events (company_id, invoice_id, event_type, created_by)
  VALUES (v_invoice.company_id, p_invoice_id, 'cancelled', auth.uid());
END;
$$;

CREATE OR REPLACE FUNCTION public.create_credit_note(
  p_invoice_id uuid,
  p_credit_date date,
  p_lines jsonb
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_invoice public.sales_invoices%ROWTYPE;
  v_id uuid;
  v_line jsonb;
BEGIN
  SELECT * INTO v_invoice FROM public.sales_invoices WHERE id = p_invoice_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'invoice not found'; END IF;
  PERFORM public.require_permission(v_invoice.company_id, 'ar.credit_note.create');
  IF v_invoice.status NOT IN ('posted', 'partially_paid', 'paid', 'overdue') THEN
    RAISE EXCEPTION 'credit note requires a posted invoice';
  END IF;
  INSERT INTO public.sales_credit_notes (company_id, customer_id, invoice_id, credit_date, created_by)
  VALUES (v_invoice.company_id, v_invoice.customer_id, v_invoice.id, p_credit_date, auth.uid())
  RETURNING id INTO v_id;
  FOR v_line IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
    INSERT INTO public.sales_credit_note_lines (
      company_id, credit_note_id, invoice_line_id, description, quantity, amount, tax_amount
    ) VALUES (
      v_invoice.company_id, v_id, NULLIF(v_line ->> 'invoice_line_id', '')::uuid,
      v_line ->> 'description', (v_line ->> 'quantity')::numeric,
      (v_line ->> 'amount')::numeric, COALESCE((v_line ->> 'tax_amount')::numeric, 0)
    );
  END LOOP;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.post_credit_note(p_credit_note_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_note public.sales_credit_notes%ROWTYPE;
  v_invoice public.sales_invoices%ROWTYPE;
  v_settings public.ar_settings%ROWTYPE;
  v_journal_id uuid;
  v_total numeric(20,4);
  v_tax numeric(20,4);
  v_functional numeric(20,4);
  v_tax_functional numeric(20,4);
  v_revenue numeric(20,4);
  v_number text;
  v_line integer := 1;
BEGIN
  SELECT * INTO v_note FROM public.sales_credit_notes WHERE id = p_credit_note_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'credit note not found'; END IF;
  PERFORM public.require_permission(v_note.company_id, 'ar.credit_note.post');
  IF v_note.status <> 'draft' THEN RAISE EXCEPTION 'credit note is already posted'; END IF;
  SELECT * INTO v_invoice FROM public.sales_invoices WHERE id = v_note.invoice_id FOR UPDATE;
  IF v_invoice.company_id <> v_note.company_id OR v_invoice.customer_id <> v_note.customer_id THEN
    RAISE EXCEPTION 'credit note does not match the invoice';
  END IF;
  IF v_invoice.status NOT IN ('posted', 'partially_paid', 'paid', 'overdue') THEN
    RAISE EXCEPTION 'credit note requires a posted invoice';
  END IF;

  SELECT COALESCE(sum(amount), 0), COALESCE(sum(tax_amount), 0) INTO v_total, v_tax
  FROM public.sales_credit_note_lines WHERE credit_note_id = p_credit_note_id;
  IF v_total <= 0 OR v_tax < 0 OR v_tax > v_total THEN
    RAISE EXCEPTION 'credit note amounts are invalid';
  END IF;
  IF v_total > v_invoice.outstanding_amount THEN
    RAISE EXCEPTION 'credit exceeds the invoice outstanding balance';
  END IF;

  v_settings := public.ar_settings_for(v_note.company_id);
  IF v_tax > 0 AND v_settings.tax_account_id IS NULL THEN
    RAISE EXCEPTION 'tax account mapping is missing';
  END IF;
  v_functional := round(v_total * v_invoice.exchange_rate, 4);
  v_tax_functional := round(v_tax * v_invoice.exchange_rate, 4);
  v_revenue := v_functional - v_tax_functional;
  v_number := public.next_document_number(v_note.company_id, 'sales_credit_note', 'CN-');

  INSERT INTO public.journal_entries (company_id, journal_date, description, source_type, source_id, status, created_by)
  VALUES (v_note.company_id, v_note.credit_date, 'Credit note ' || v_number, 'sales_credit_note', v_note.id, 'draft', auth.uid())
  RETURNING id INTO v_journal_id;

  v_line := public.ar_insert_journal_line(v_note.company_id, v_journal_id, v_line, v_settings.revenue_account_id, 'Sales revenue reversal', v_revenue, 0);
  IF v_tax_functional > 0 THEN
    v_line := public.ar_insert_journal_line(v_note.company_id, v_journal_id, v_line, v_settings.tax_account_id, 'Output tax reversal', v_tax_functional, 0);
  END IF;
  PERFORM public.ar_insert_journal_line(v_note.company_id, v_journal_id, v_line, v_settings.receivable_account_id, 'Accounts receivable', 0, v_functional);

  PERFORM public.post_journal_authorized(v_journal_id, 'ar.credit_note.post', 'sales_credit_note');
  UPDATE public.sales_credit_notes
  SET status = 'posted', credit_note_number = v_number, total = v_total, tax_total = v_tax, journal_id = v_journal_id
  WHERE id = p_credit_note_id AND status = 'draft';
  UPDATE public.sales_invoices
  SET outstanding_amount = outstanding_amount - v_total,
      status = CASE
        WHEN outstanding_amount - v_total = 0 AND v_total = total THEN 'credited'
        WHEN outstanding_amount - v_total = 0 THEN 'paid'
        ELSE status
      END
  WHERE id = v_invoice.id;
  INSERT INTO public.sales_invoice_adjustments (company_id, invoice_id, adjustment_type, source_id, amount)
  VALUES (v_note.company_id, v_invoice.id, 'credit_note', v_note.id, v_total);
  INSERT INTO public.sales_invoice_events (company_id, invoice_id, event_type, detail, created_by)
  VALUES (v_note.company_id, v_invoice.id, 'credited', jsonb_build_object('credit_note_id', v_note.id, 'amount', v_total), auth.uid());
  RETURN v_journal_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_debit_note(
  p_company_id uuid,
  p_customer_id uuid,
  p_debit_date date,
  p_lines jsonb,
  p_invoice_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid;
  v_line jsonb;
  v_invoice public.sales_invoices%ROWTYPE;
  v_rate numeric(20,8) := 1;
  v_currency char(3) := 'MYR';
BEGIN
  PERFORM public.require_permission(p_company_id, 'ar.debit_note.create');
  PERFORM public.ar_require_customer(p_company_id, p_customer_id);
  IF p_invoice_id IS NOT NULL THEN
    SELECT * INTO v_invoice FROM public.sales_invoices WHERE id = p_invoice_id;
    IF NOT FOUND OR v_invoice.company_id <> p_company_id OR v_invoice.customer_id <> p_customer_id THEN
      RAISE EXCEPTION 'debit note invoice does not belong to this customer';
    END IF;
    v_rate := v_invoice.exchange_rate;
    v_currency := v_invoice.currency;
  END IF;
  INSERT INTO public.sales_debit_notes (
    company_id, customer_id, invoice_id, debit_date, due_date, currency, exchange_rate, created_by
  ) VALUES (
    p_company_id, p_customer_id, p_invoice_id, p_debit_date, p_debit_date, v_currency, v_rate, auth.uid()
  ) RETURNING id INTO v_id;
  FOR v_line IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
    INSERT INTO public.sales_debit_note_lines (company_id, debit_note_id, description, amount, tax_amount)
    VALUES (
      p_company_id, v_id, v_line ->> 'description',
      (v_line ->> 'amount')::numeric, COALESCE((v_line ->> 'tax_amount')::numeric, 0)
    );
  END LOOP;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.post_debit_note(p_debit_note_id uuid)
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
  v_settings := public.ar_settings_for(v_note.company_id);
  IF v_tax > 0 AND v_settings.tax_account_id IS NULL THEN
    RAISE EXCEPTION 'tax account mapping is missing';
  END IF;
  v_functional := round(v_total * v_note.exchange_rate, 4);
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

CREATE OR REPLACE FUNCTION public.create_customer_receipt(
  p_company_id uuid,
  p_customer_id uuid,
  p_receipt_date date,
  p_method text,
  p_amount numeric,
  p_currency text DEFAULT 'MYR',
  p_exchange_rate numeric DEFAULT 1
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid;
BEGIN
  PERFORM public.require_permission(p_company_id, 'ar.receipt.create');
  PERFORM public.ar_require_customer(p_company_id, p_customer_id);
  IF p_amount <= 0 THEN RAISE EXCEPTION 'receipt amount must be greater than zero'; END IF;
  IF p_currency <> 'MYR' AND COALESCE(p_exchange_rate, 1) = 1 THEN
    RAISE EXCEPTION 'foreign currency receipt requires an exchange rate';
  END IF;
  INSERT INTO public.customer_receipts (
    company_id, customer_id, receipt_date, method, currency, exchange_rate, amount, created_by
  ) VALUES (
    p_company_id, p_customer_id, p_receipt_date, p_method, p_currency, COALESCE(p_exchange_rate, 1), p_amount, auth.uid()
  ) RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.post_customer_receipt(p_receipt_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_receipt public.customer_receipts%ROWTYPE;
  v_settings public.ar_settings%ROWTYPE;
  v_journal_id uuid;
  v_number text;
  v_bank uuid;
  v_functional numeric(20,4);
BEGIN
  SELECT * INTO v_receipt FROM public.customer_receipts WHERE id = p_receipt_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'receipt not found'; END IF;
  PERFORM public.require_permission(v_receipt.company_id, 'ar.receipt.post');
  IF v_receipt.status <> 'draft' OR v_receipt.journal_id IS NOT NULL THEN
    RAISE EXCEPTION 'receipt is already posted';
  END IF;
  PERFORM public.ar_require_customer(v_receipt.company_id, v_receipt.customer_id);
  v_settings := public.ar_settings_for(v_receipt.company_id);
  v_bank := CASE
    WHEN v_receipt.method = 'cash' THEN COALESCE(v_settings.cash_account_id, v_settings.bank_account_id)
    ELSE v_settings.bank_account_id
  END;
  v_functional := round(v_receipt.amount * v_receipt.exchange_rate, 4);
  v_number := public.next_document_number(v_receipt.company_id, 'customer_receipt', 'RC-');

  INSERT INTO public.journal_entries (company_id, journal_date, description, source_type, source_id, status, created_by)
  VALUES (v_receipt.company_id, v_receipt.receipt_date, 'Receipt ' || v_number, 'customer_receipt', v_receipt.id, 'draft', auth.uid())
  RETURNING id INTO v_journal_id;
  PERFORM public.ar_insert_journal_line(v_receipt.company_id, v_journal_id, 1, v_bank, 'Bank or cash', v_functional, 0);
  PERFORM public.ar_insert_journal_line(v_receipt.company_id, v_journal_id, 2, v_settings.advances_account_id, 'Customer advances', 0, v_functional);
  PERFORM public.post_journal_authorized(v_journal_id, 'ar.receipt.post', 'customer_receipt');

  UPDATE public.customer_receipts
  SET status = 'posted', receipt_number = v_number, journal_id = v_journal_id,
      functional_amount = v_functional, unallocated_amount = amount
  WHERE id = p_receipt_id AND status = 'draft';
  IF NOT FOUND THEN RAISE EXCEPTION 'receipt is already posted'; END IF;
  RETURN v_journal_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.ar_apply_allocation(
  p_receipt public.customer_receipts,
  p_amount numeric,
  p_invoice_rate numeric,
  p_source_id uuid
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_settings public.ar_settings%ROWTYPE;
  v_journal_id uuid;
  v_receipt_functional numeric(20,4);
  v_target_functional numeric(20,4);
  v_fx numeric(20,4);
  v_line integer := 1;
BEGIN
  v_settings := public.ar_settings_for(p_receipt.company_id);
  v_receipt_functional := round(p_amount * p_receipt.exchange_rate, 4);
  v_target_functional := round(p_amount * p_invoice_rate, 4);
  v_fx := v_receipt_functional - v_target_functional;
  IF v_fx <> 0 AND (v_settings.fx_gain_account_id IS NULL OR v_settings.fx_loss_account_id IS NULL) THEN
    RAISE EXCEPTION 'foreign exchange account mapping is missing';
  END IF;

  INSERT INTO public.journal_entries (company_id, journal_date, description, source_type, source_id, status, created_by)
  VALUES (p_receipt.company_id, p_receipt.receipt_date, 'Receipt allocation', 'customer_receipt', p_source_id, 'draft', auth.uid())
  RETURNING id INTO v_journal_id;

  v_line := public.ar_insert_journal_line(
    p_receipt.company_id, v_journal_id, v_line, v_settings.advances_account_id, 'Apply customer advance',
    v_receipt_functional, 0
  );
  v_line := public.ar_insert_journal_line(
    p_receipt.company_id, v_journal_id, v_line, v_settings.receivable_account_id, 'Accounts receivable',
    0, v_target_functional
  );
  IF v_fx > 0 THEN
    PERFORM public.ar_insert_journal_line(p_receipt.company_id, v_journal_id, v_line, v_settings.fx_gain_account_id, 'Realised FX gain', 0, v_fx);
  ELSIF v_fx < 0 THEN
    PERFORM public.ar_insert_journal_line(p_receipt.company_id, v_journal_id, v_line, v_settings.fx_loss_account_id, 'Realised FX loss', -v_fx, 0);
  END IF;
  PERFORM public.post_journal_authorized(v_journal_id, 'ar.receipt.allocate', 'customer_receipt');
  RETURN v_journal_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.allocate_customer_receipt(p_receipt_id uuid, p_invoice_id uuid, p_amount numeric)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_receipt public.customer_receipts%ROWTYPE;
  v_invoice public.sales_invoices%ROWTYPE;
  v_id uuid;
  v_journal_id uuid;
BEGIN
  SELECT * INTO v_receipt FROM public.customer_receipts WHERE id = p_receipt_id FOR UPDATE;
  SELECT * INTO v_invoice FROM public.sales_invoices WHERE id = p_invoice_id FOR UPDATE;
  IF v_receipt.id IS NULL OR v_invoice.id IS NULL THEN RAISE EXCEPTION 'receipt or invoice not found'; END IF;
  IF v_receipt.status <> 'posted' THEN RAISE EXCEPTION 'receipt is not posted'; END IF;
  PERFORM public.require_permission(v_receipt.company_id, 'ar.receipt.allocate');
  IF v_invoice.company_id <> v_receipt.company_id OR v_invoice.customer_id <> v_receipt.customer_id THEN
    RAISE EXCEPTION 'receipt and invoice must belong to the same customer and company';
  END IF;
  IF v_receipt.currency <> v_invoice.currency THEN
    RAISE EXCEPTION 'receipt and invoice currencies must match';
  END IF;
  IF v_invoice.status NOT IN ('posted', 'partially_paid', 'overdue') THEN
    RAISE EXCEPTION 'invoice cannot receive an allocation';
  END IF;
  IF p_amount <= 0 OR p_amount > v_receipt.unallocated_amount OR p_amount > v_invoice.outstanding_amount THEN
    RAISE EXCEPTION 'allocation exceeds the receipt or invoice balance';
  END IF;

  INSERT INTO public.customer_receipt_allocations (company_id, receipt_id, invoice_id, amount)
  VALUES (v_receipt.company_id, p_receipt_id, p_invoice_id, p_amount)
  RETURNING id INTO v_id;

  v_journal_id := public.ar_apply_allocation(v_receipt, p_amount, v_invoice.exchange_rate, v_id);
  UPDATE public.customer_receipt_allocations SET journal_id = v_journal_id WHERE id = v_id;
  UPDATE public.customer_receipts SET unallocated_amount = unallocated_amount - p_amount WHERE id = p_receipt_id;
  UPDATE public.sales_invoices
  SET outstanding_amount = outstanding_amount - p_amount,
      status = CASE WHEN outstanding_amount - p_amount = 0 THEN 'paid' ELSE 'partially_paid' END
  WHERE id = p_invoice_id;
  INSERT INTO public.sales_invoice_adjustments (company_id, invoice_id, adjustment_type, source_id, amount)
  VALUES (v_receipt.company_id, p_invoice_id, 'receipt', v_id, p_amount);
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.allocate_receipt_to_debit_note(p_receipt_id uuid, p_debit_note_id uuid, p_amount numeric)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_receipt public.customer_receipts%ROWTYPE;
  v_note public.sales_debit_notes%ROWTYPE;
  v_id uuid;
  v_journal_id uuid;
BEGIN
  SELECT * INTO v_receipt FROM public.customer_receipts WHERE id = p_receipt_id FOR UPDATE;
  SELECT * INTO v_note FROM public.sales_debit_notes WHERE id = p_debit_note_id FOR UPDATE;
  IF v_receipt.status <> 'posted' OR v_note.status <> 'posted' THEN
    RAISE EXCEPTION 'receipt and debit note must be posted';
  END IF;
  PERFORM public.require_permission(v_receipt.company_id, 'ar.receipt.allocate');
  IF v_note.company_id <> v_receipt.company_id OR v_note.customer_id <> v_receipt.customer_id OR v_note.currency <> v_receipt.currency THEN
    RAISE EXCEPTION 'receipt and debit note must belong to the same customer, company, and currency';
  END IF;
  IF p_amount <= 0 OR p_amount > v_receipt.unallocated_amount OR p_amount > v_note.outstanding_amount THEN
    RAISE EXCEPTION 'allocation exceeds the receipt or debit note balance';
  END IF;
  INSERT INTO public.customer_receipt_allocations (company_id, receipt_id, debit_note_id, amount)
  VALUES (v_receipt.company_id, p_receipt_id, p_debit_note_id, p_amount)
  RETURNING id INTO v_id;
  v_journal_id := public.ar_apply_allocation(v_receipt, p_amount, v_note.exchange_rate, v_id);
  UPDATE public.customer_receipt_allocations SET journal_id = v_journal_id WHERE id = v_id;
  UPDATE public.customer_receipts SET unallocated_amount = unallocated_amount - p_amount WHERE id = p_receipt_id;
  UPDATE public.sales_debit_notes SET outstanding_amount = outstanding_amount - p_amount WHERE id = p_debit_note_id;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.unallocate_customer_receipt(p_allocation_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_alloc public.customer_receipt_allocations%ROWTYPE;
  v_original public.journal_entries%ROWTYPE;
  v_reversal_id uuid;
BEGIN
  SELECT * INTO v_alloc FROM public.customer_receipt_allocations WHERE id = p_allocation_id FOR UPDATE;
  IF NOT FOUND OR v_alloc.status <> 'posted' THEN RAISE EXCEPTION 'allocation not found'; END IF;
  PERFORM public.require_permission(v_alloc.company_id, 'ar.receipt.allocate');

  SELECT * INTO v_original FROM public.journal_entries WHERE id = v_alloc.journal_id FOR UPDATE;
  INSERT INTO public.journal_entries (
    company_id, journal_date, description, source_type, source_id, status, reversal_of_id, created_by
  ) VALUES (
    v_original.company_id, v_original.journal_date, 'Unallocate receipt', 'reversal', v_alloc.id, 'draft', v_original.id, auth.uid()
  ) RETURNING id INTO v_reversal_id;
  INSERT INTO public.journal_lines (company_id, journal_id, line_number, account_id, description, debit, credit)
  SELECT company_id, v_reversal_id, line_number, account_id, description, credit, debit
  FROM public.journal_lines WHERE journal_id = v_original.id ORDER BY line_number;
  PERFORM public.post_journal_authorized(v_reversal_id, 'ar.receipt.allocate', 'reversal');
  UPDATE public.journal_entries SET status = 'reversed' WHERE id = v_original.id AND status = 'posted';

  UPDATE public.customer_receipt_allocations SET status = 'unallocated' WHERE id = p_allocation_id;
  UPDATE public.customer_receipts SET unallocated_amount = unallocated_amount + v_alloc.amount WHERE id = v_alloc.receipt_id;
  IF v_alloc.invoice_id IS NOT NULL THEN
    UPDATE public.sales_invoices
    SET outstanding_amount = outstanding_amount + v_alloc.amount,
        status = CASE WHEN outstanding_amount + v_alloc.amount = total THEN 'posted' ELSE 'partially_paid' END
    WHERE id = v_alloc.invoice_id;
  ELSE
    UPDATE public.sales_debit_notes
    SET outstanding_amount = outstanding_amount + v_alloc.amount
    WHERE id = v_alloc.debit_note_id;
  END IF;
  PERFORM public.write_audit(v_alloc.company_id, 'receipt.unallocated', 'receipt_allocation', p_allocation_id::text, NULL, NULL);
END;
$$;

CREATE OR REPLACE FUNCTION public.cancel_customer_receipt(p_receipt_id uuid, p_reason text)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_receipt public.customer_receipts%ROWTYPE;
  v_original public.journal_entries%ROWTYPE;
  v_reversal_id uuid;
BEGIN
  SELECT * INTO v_receipt FROM public.customer_receipts WHERE id = p_receipt_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'receipt not found'; END IF;
  PERFORM public.require_permission(v_receipt.company_id, 'ar.receipt.post');
  IF v_receipt.status <> 'posted' THEN RAISE EXCEPTION 'only a posted receipt can be cancelled'; END IF;
  IF v_receipt.unallocated_amount <> v_receipt.amount THEN
    RAISE EXCEPTION 'unallocate the receipt before cancellation';
  END IF;
  IF EXISTS (SELECT 1 FROM public.customer_refunds WHERE receipt_id = p_receipt_id AND status = 'posted') THEN
    RAISE EXCEPTION 'a refunded receipt cannot be cancelled';
  END IF;
  IF p_reason IS NULL OR length(trim(p_reason)) = 0 THEN RAISE EXCEPTION 'cancellation reason is required'; END IF;

  SELECT * INTO v_original FROM public.journal_entries WHERE id = v_receipt.journal_id FOR UPDATE;
  INSERT INTO public.journal_entries (
    company_id, journal_date, description, source_type, source_id, status, reversal_of_id, created_by
  ) VALUES (
    v_receipt.company_id, v_receipt.receipt_date, 'Cancel receipt ' || v_receipt.receipt_number,
    'reversal', v_receipt.id, 'draft', v_original.id, auth.uid()
  ) RETURNING id INTO v_reversal_id;
  INSERT INTO public.journal_lines (company_id, journal_id, line_number, account_id, description, debit, credit)
  SELECT company_id, v_reversal_id, line_number, account_id, description, credit, debit
  FROM public.journal_lines WHERE journal_id = v_original.id;
  PERFORM public.post_journal_authorized(v_reversal_id, 'ar.receipt.post', 'reversal');
  UPDATE public.journal_entries SET status = 'reversed' WHERE id = v_original.id AND status = 'posted';
  UPDATE public.customer_receipts SET status = 'cancelled', unallocated_amount = 0 WHERE id = p_receipt_id;
  PERFORM public.write_audit(
    v_receipt.company_id, 'receipt.cancelled', 'customer_receipt', p_receipt_id::text, NULL,
    jsonb_build_object('reason', trim(p_reason), 'reversal_journal_id', v_reversal_id)
  );
  RETURN v_reversal_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_customer_refund(
  p_receipt_id uuid,
  p_refund_date date,
  p_amount numeric
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_receipt public.customer_receipts%ROWTYPE;
  v_id uuid;
BEGIN
  SELECT * INTO v_receipt FROM public.customer_receipts WHERE id = p_receipt_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'receipt not found'; END IF;
  PERFORM public.require_permission(v_receipt.company_id, 'ar.receipt.refund');
  IF v_receipt.status <> 'posted' THEN RAISE EXCEPTION 'refund requires a posted receipt'; END IF;
  IF p_amount <= 0 OR p_amount > v_receipt.unallocated_amount THEN
    RAISE EXCEPTION 'refund exceeds the unallocated receipt balance';
  END IF;
  INSERT INTO public.customer_refunds (company_id, customer_id, receipt_id, refund_date, amount)
  VALUES (v_receipt.company_id, v_receipt.customer_id, v_receipt.id, p_refund_date, p_amount)
  RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.post_customer_refund(p_refund_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_refund public.customer_refunds%ROWTYPE;
  v_receipt public.customer_receipts%ROWTYPE;
  v_settings public.ar_settings%ROWTYPE;
  v_journal_id uuid;
  v_number text;
  v_functional numeric(20,4);
BEGIN
  SELECT * INTO v_refund FROM public.customer_refunds WHERE id = p_refund_id FOR UPDATE;
  SELECT * INTO v_receipt FROM public.customer_receipts WHERE id = v_refund.receipt_id FOR UPDATE;
  PERFORM public.require_permission(v_refund.company_id, 'ar.receipt.refund');
  IF v_refund.status <> 'draft' OR v_receipt.status <> 'posted' THEN
    RAISE EXCEPTION 'refund requires a posted receipt';
  END IF;
  IF v_refund.amount > v_receipt.unallocated_amount THEN
    RAISE EXCEPTION 'refund exceeds the unallocated receipt balance';
  END IF;
  v_settings := public.ar_settings_for(v_refund.company_id);
  v_functional := round(v_refund.amount * v_receipt.exchange_rate, 4);
  v_number := public.next_document_number(v_refund.company_id, 'customer_refund', 'RF-');
  INSERT INTO public.journal_entries (company_id, journal_date, description, source_type, source_id, status, created_by)
  VALUES (v_refund.company_id, v_refund.refund_date, 'Refund ' || v_number, 'customer_refund', v_refund.id, 'draft', auth.uid())
  RETURNING id INTO v_journal_id;
  PERFORM public.ar_insert_journal_line(v_refund.company_id, v_journal_id, 1, v_settings.advances_account_id, 'Customer advances', v_functional, 0);
  PERFORM public.ar_insert_journal_line(v_refund.company_id, v_journal_id, 2, v_settings.bank_account_id, 'Bank', 0, v_functional);
  PERFORM public.post_journal_authorized(v_journal_id, 'ar.receipt.refund', 'customer_refund');
  UPDATE public.customer_receipts SET unallocated_amount = unallocated_amount - v_refund.amount WHERE id = v_receipt.id;
  UPDATE public.customer_refunds
  SET status = 'posted', refund_number = v_number, journal_id = v_journal_id
  WHERE id = p_refund_id AND status = 'draft';
  INSERT INTO public.customer_refund_allocations (company_id, refund_id, receipt_id, amount)
  VALUES (v_refund.company_id, p_refund_id, v_receipt.id, v_refund.amount);
  RETURN v_journal_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.import_customer_opening_balances(
  p_company_id uuid,
  p_fiscal_year_id uuid,
  p_opening_date date,
  p_source_reference text,
  p_items jsonb
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid;
  v_item jsonb;
  v_year public.fiscal_years%ROWTYPE;
BEGIN
  PERFORM public.require_permission(p_company_id, 'opening_balance.post');
  SELECT * INTO v_year FROM public.fiscal_years WHERE id = p_fiscal_year_id AND company_id = p_company_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'fiscal year not found'; END IF;
  IF p_opening_date <> v_year.starts_on THEN
    RAISE EXCEPTION 'customer opening balances must be dated on the first day of the fiscal year';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.customer_opening_batches
    WHERE company_id = p_company_id AND fiscal_year_id = p_fiscal_year_id
  ) THEN
    RAISE EXCEPTION 'customer opening balances are already imported for this fiscal year';
  END IF;
  INSERT INTO public.customer_opening_batches (
    company_id, fiscal_year_id, opening_date, source_reference
  ) VALUES (
    p_company_id, p_fiscal_year_id, p_opening_date, p_source_reference
  ) RETURNING id INTO v_id;

  FOR v_item IN SELECT value FROM jsonb_array_elements(p_items) LOOP
    PERFORM public.ar_customer_in_company(p_company_id, (v_item ->> 'customer_id')::uuid);
    INSERT INTO public.customer_opening_items (
      company_id, batch_id, customer_id, invoice_reference, invoice_date, due_date,
      currency, exchange_rate, amount
    ) VALUES (
      p_company_id, v_id, (v_item ->> 'customer_id')::uuid, v_item ->> 'invoice_reference',
      COALESCE((v_item ->> 'invoice_date')::date, p_opening_date),
      COALESCE((v_item ->> 'due_date')::date, p_opening_date),
      COALESCE(v_item ->> 'currency', 'MYR'),
      COALESCE((v_item ->> 'exchange_rate')::numeric, 1),
      (v_item ->> 'amount')::numeric
    );
  END LOOP;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.post_customer_opening_balances(p_batch_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_batch public.customer_opening_batches%ROWTYPE;
  v_settings public.ar_settings%ROWTYPE;
  v_total numeric(20,4);
  v_control numeric(20,4);
  v_journal_id uuid;
  v_item record;
  v_invoice_id uuid;
BEGIN
  SELECT * INTO v_batch FROM public.customer_opening_batches WHERE id = p_batch_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'opening batch not found'; END IF;
  PERFORM public.require_permission(v_batch.company_id, 'opening_balance.post');
  IF v_batch.status = 'posted' THEN RAISE EXCEPTION 'customer opening balances are already posted'; END IF;

  SELECT COALESCE(sum(round(amount * exchange_rate, 4)), 0) INTO v_total
  FROM public.customer_opening_items WHERE batch_id = p_batch_id;
  IF v_total <= 0 THEN RAISE EXCEPTION 'customer opening balance must be greater than zero'; END IF;

  v_settings := public.ar_settings_for(v_batch.company_id);
  SELECT COALESCE(sum(jl.debit - jl.credit), 0) INTO v_control
  FROM public.journal_lines jl
  JOIN public.journal_entries je ON je.id = jl.journal_id
  WHERE je.company_id = v_batch.company_id
    AND jl.account_id = v_settings.receivable_account_id
    AND je.status IN ('posted', 'reversed')
    AND je.journal_date <= v_batch.opening_date;

  IF v_control = 0 THEN
    INSERT INTO public.journal_entries (company_id, journal_date, description, source_type, source_id, status, created_by)
    VALUES (v_batch.company_id, v_batch.opening_date, 'Customer opening balances', 'ar_opening_balance', v_batch.id, 'draft', auth.uid())
    RETURNING id INTO v_journal_id;
    PERFORM public.ar_insert_journal_line(v_batch.company_id, v_journal_id, 1, v_settings.receivable_account_id, 'Accounts receivable', v_total, 0);
    PERFORM public.ar_insert_journal_line(v_batch.company_id, v_journal_id, 2, v_settings.opening_equity_account_id, 'Opening equity', 0, v_total);
    PERFORM public.post_journal_authorized(v_journal_id, 'opening_balance.post', 'ar_opening_balance');
  ELSIF v_control <> v_total THEN
    RAISE EXCEPTION 'customer opening balances do not match the AR control account';
  ELSE
    SELECT je.id INTO v_journal_id
    FROM public.journal_entries je
    WHERE je.company_id = v_batch.company_id
      AND je.source_type = 'opening_balance'
      AND je.status = 'posted'
    ORDER BY je.posted_at
    LIMIT 1;
  END IF;

  FOR v_item IN SELECT * FROM public.customer_opening_items WHERE batch_id = p_batch_id LOOP
    INSERT INTO public.sales_invoices (
      company_id, customer_id, invoice_number, invoice_date, due_date, currency, exchange_rate,
      subtotal, tax_total, total, functional_total, outstanding_amount, is_opening, status,
      journal_id, posted_by, posted_at, created_by
    ) VALUES (
      v_item.company_id, v_item.customer_id,
      COALESCE(v_item.invoice_reference, public.next_document_number(v_item.company_id, 'ar_opening_invoice', 'OPN-')),
      COALESCE(v_item.invoice_date, v_batch.opening_date),
      COALESCE(v_item.due_date, v_batch.opening_date),
      v_item.currency, v_item.exchange_rate,
      v_item.amount, 0, v_item.amount, round(v_item.amount * v_item.exchange_rate, 4),
      v_item.amount, true, 'posted', v_journal_id, auth.uid(), now(), auth.uid()
    ) RETURNING id INTO v_invoice_id;
    UPDATE public.customer_opening_items SET invoice_id = v_invoice_id WHERE id = v_item.id;
  END LOOP;

  UPDATE public.customer_opening_batches SET status = 'posted', journal_id = v_journal_id WHERE id = p_batch_id;
  RETURN v_journal_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.customer_statement_opening(
  p_company_id uuid,
  p_customer_id uuid,
  p_from date
)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_balance numeric(20,4);
BEGIN
  PERFORM public.require_permission(p_company_id, 'ar.statement.read');
  PERFORM public.ar_customer_in_company(p_company_id, p_customer_id);
  SELECT
    COALESCE((SELECT sum(total) FROM public.sales_invoices WHERE company_id = p_company_id AND customer_id = p_customer_id AND status IN ('posted', 'partially_paid', 'paid', 'overdue', 'credited') AND invoice_date < p_from), 0)
    + COALESCE((SELECT sum(total) FROM public.sales_debit_notes WHERE company_id = p_company_id AND customer_id = p_customer_id AND status = 'posted' AND debit_date < p_from), 0)
    + COALESCE((SELECT sum(amount) FROM public.customer_refunds WHERE company_id = p_company_id AND customer_id = p_customer_id AND status = 'posted' AND refund_date < p_from), 0)
    - COALESCE((SELECT sum(total) FROM public.sales_credit_notes WHERE company_id = p_company_id AND customer_id = p_customer_id AND status = 'posted' AND credit_date < p_from), 0)
    - COALESCE((SELECT sum(amount) FROM public.customer_receipts WHERE company_id = p_company_id AND customer_id = p_customer_id AND status = 'posted' AND receipt_date < p_from), 0)
  INTO v_balance;
  RETURN v_balance;
END;
$$;

CREATE OR REPLACE FUNCTION public.customer_statement(p_company_id uuid, p_customer_id uuid, p_from date, p_to date)
RETURNS TABLE (
  entry_date date,
  document_type text,
  document_number text,
  debit numeric,
  credit numeric,
  balance numeric
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_opening numeric(20,4);
BEGIN
  PERFORM public.require_permission(p_company_id, 'ar.statement.read');
  PERFORM public.ar_customer_in_company(p_company_id, p_customer_id);
  v_opening := public.customer_statement_opening(p_company_id, p_customer_id, p_from);
  RETURN QUERY
  WITH movements AS (
    SELECT p_from AS entry_date, 'opening'::text AS document_type, 'OPENING'::text AS document_number, v_opening AS debit, 0::numeric AS credit, 0 AS sort_key
    UNION ALL
    SELECT invoice_date, 'invoice', invoice_number, total, 0::numeric, 1
    FROM public.sales_invoices
    WHERE company_id = p_company_id AND customer_id = p_customer_id
      AND status IN ('posted', 'partially_paid', 'paid', 'overdue', 'credited')
      AND invoice_date BETWEEN p_from AND p_to
    UNION ALL
    SELECT credit_date, 'credit_note', credit_note_number, 0, total, 2
    FROM public.sales_credit_notes
    WHERE company_id = p_company_id AND customer_id = p_customer_id AND status = 'posted'
      AND credit_date BETWEEN p_from AND p_to
    UNION ALL
    SELECT debit_date, 'debit_note', debit_note_number, total, 0, 3
    FROM public.sales_debit_notes
    WHERE company_id = p_company_id AND customer_id = p_customer_id AND status = 'posted'
      AND debit_date BETWEEN p_from AND p_to
    UNION ALL
    SELECT receipt_date, 'receipt', receipt_number, 0, amount, 4
    FROM public.customer_receipts
    WHERE company_id = p_company_id AND customer_id = p_customer_id AND status = 'posted'
      AND receipt_date BETWEEN p_from AND p_to
    UNION ALL
    SELECT r.refund_date, 'refund', r.refund_number, r.amount, 0, 5
    FROM public.customer_refunds r
    WHERE r.company_id = p_company_id AND r.customer_id = p_customer_id AND r.status = 'posted'
      AND r.refund_date BETWEEN p_from AND p_to
  )
  SELECT m.entry_date, m.document_type, m.document_number, m.debit, m.credit,
         sum(m.debit - m.credit) OVER (ORDER BY m.entry_date, m.sort_key, m.document_number)
  FROM movements m
  ORDER BY m.entry_date, m.sort_key, m.document_number;
END;
$$;

CREATE OR REPLACE FUNCTION public.ar_aging(p_company_id uuid, p_as_of date)
RETURNS TABLE (
  customer_id uuid,
  customer_code text,
  current_amount numeric,
  days_1_30 numeric,
  days_31_60 numeric,
  days_61_90 numeric,
  days_over_90 numeric,
  total_outstanding numeric,
  functional_outstanding numeric
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  PERFORM public.require_permission(p_company_id, 'ar.aging.read');
  RETURN QUERY
  WITH open_items AS (
    SELECT i.customer_id, i.due_date, i.outstanding_amount, round(i.outstanding_amount * i.exchange_rate, 4) AS functional_amount
    FROM public.sales_invoices i
    WHERE i.company_id = p_company_id
      AND i.status IN ('posted', 'partially_paid', 'overdue')
      AND i.invoice_date <= p_as_of
      AND i.outstanding_amount > 0
    UNION ALL
    SELECT d.customer_id, COALESCE(d.due_date, d.debit_date), d.outstanding_amount, round(d.outstanding_amount * d.exchange_rate, 4)
    FROM public.sales_debit_notes d
    WHERE d.company_id = p_company_id
      AND d.status = 'posted'
      AND d.invoice_id IS NULL
      AND d.debit_date <= p_as_of
      AND d.outstanding_amount > 0
  )
  SELECT
    c.id,
    c.customer_code,
    COALESCE(sum(o.outstanding_amount) FILTER (WHERE p_as_of <= o.due_date), 0),
    COALESCE(sum(o.outstanding_amount) FILTER (WHERE p_as_of - o.due_date BETWEEN 1 AND 30), 0),
    COALESCE(sum(o.outstanding_amount) FILTER (WHERE p_as_of - o.due_date BETWEEN 31 AND 60), 0),
    COALESCE(sum(o.outstanding_amount) FILTER (WHERE p_as_of - o.due_date BETWEEN 61 AND 90), 0),
    COALESCE(sum(o.outstanding_amount) FILTER (WHERE p_as_of - o.due_date > 90), 0),
    COALESCE(sum(o.outstanding_amount), 0),
    COALESCE(sum(o.functional_amount), 0)
  FROM public.customers c
  LEFT JOIN open_items o ON o.customer_id = c.id
  WHERE c.company_id = p_company_id
  GROUP BY c.id, c.customer_code
  ORDER BY c.customer_code;
END;
$$;

CREATE OR REPLACE FUNCTION public.ar_control_balance(p_company_id uuid, p_as_of date)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_settings public.ar_settings%ROWTYPE;
  v_balance numeric(20,4);
BEGIN
  PERFORM public.require_permission(p_company_id, 'ar.aging.read');
  v_settings := public.ar_settings_for(p_company_id);
  SELECT COALESCE(sum(jl.debit - jl.credit), 0) INTO v_balance
  FROM public.journal_lines jl
  JOIN public.journal_entries je ON je.id = jl.journal_id
  WHERE je.company_id = p_company_id
    AND jl.account_id = v_settings.receivable_account_id
    AND je.status IN ('posted', 'reversed')
    AND je.journal_date <= p_as_of;
  RETURN v_balance;
END;
$$;

CREATE OR REPLACE FUNCTION public.queue_myinvois_submission(
  p_company_id uuid,
  p_source_type text,
  p_source_id uuid,
  p_environment text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid;
  v_status text;
  v_existing public.ar_myinvois_submissions%ROWTYPE;
BEGIN
  PERFORM public.require_permission(p_company_id, 'ar.myinvois.submit');
  IF p_environment NOT IN ('sandbox', 'production') THEN
    RAISE EXCEPTION 'MyInvois environment must be sandbox or production';
  END IF;

  IF p_source_type = 'sales_invoice' THEN
    SELECT status INTO v_status FROM public.sales_invoices WHERE id = p_source_id AND company_id = p_company_id;
    IF v_status IS NULL OR v_status NOT IN ('posted', 'partially_paid', 'paid', 'overdue', 'credited') THEN
      RAISE EXCEPTION 'only a posted invoice can be queued for MyInvois';
    END IF;
  ELSIF p_source_type = 'sales_credit_note' THEN
    SELECT status INTO v_status FROM public.sales_credit_notes WHERE id = p_source_id AND company_id = p_company_id;
    IF v_status IS DISTINCT FROM 'posted' THEN RAISE EXCEPTION 'only a posted credit note can be queued for MyInvois'; END IF;
  ELSIF p_source_type = 'sales_debit_note' THEN
    SELECT status INTO v_status FROM public.sales_debit_notes WHERE id = p_source_id AND company_id = p_company_id;
    IF v_status IS DISTINCT FROM 'posted' THEN RAISE EXCEPTION 'only a posted debit note can be queued for MyInvois'; END IF;
  ELSE
    RAISE EXCEPTION 'unsupported MyInvois source type';
  END IF;

  SELECT * INTO v_existing
  FROM public.ar_myinvois_submissions
  WHERE company_id = p_company_id AND source_type = p_source_type AND source_id = p_source_id AND environment = p_environment
  FOR UPDATE;

  IF FOUND AND v_existing.status IN ('submitted', 'valid') THEN
    RAISE EXCEPTION 'document is already submitted';
  END IF;

  INSERT INTO public.ar_myinvois_submissions (company_id, source_type, source_id, environment, status)
  VALUES (p_company_id, p_source_type, p_source_id, p_environment, 'queued')
  ON CONFLICT (company_id, source_type, source_id, environment) DO UPDATE
    SET status = 'queued', last_error = NULL
  RETURNING id INTO v_id;

  INSERT INTO public.myinvois_outbox (company_id, environment, operation, idempotency_key, payload, status, next_attempt_at)
  VALUES (
    p_company_id, p_environment, 'submit_documents',
    p_source_type || ':' || p_source_id::text || ':' || p_environment,
    jsonb_build_object('source_type', p_source_type, 'source_id', p_source_id, 'live_submit', false),
    'pending', now()
  )
  ON CONFLICT (company_id, idempotency_key) DO UPDATE
    SET status = CASE
      WHEN public.myinvois_outbox.status = 'succeeded' THEN public.myinvois_outbox.status
      ELSE 'pending'
    END,
    next_attempt_at = now();

  IF p_source_type = 'sales_invoice' THEN
    UPDATE public.sales_invoices SET myinvois_status = 'queued' WHERE id = p_source_id AND myinvois_status <> 'valid';
  END IF;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.record_myinvois_result(
  p_submission_id uuid,
  p_status text,
  p_uuid text,
  p_long_id text,
  p_submission_uid text DEFAULT NULL,
  p_error text DEFAULT NULL,
  p_response jsonb DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_row public.ar_myinvois_submissions%ROWTYPE;
BEGIN
  SELECT * INTO v_row FROM public.ar_myinvois_submissions WHERE id = p_submission_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'MyInvois submission not found'; END IF;
  PERFORM public.require_permission(v_row.company_id, 'ar.myinvois.submit');
  IF p_status NOT IN ('queued', 'submitted', 'valid', 'invalid', 'cancelled', 'failed') THEN
    RAISE EXCEPTION 'invalid MyInvois status';
  END IF;
  IF p_status = 'valid' AND (p_uuid IS NULL OR length(trim(p_uuid)) = 0 OR p_long_id IS NULL OR length(trim(p_long_id)) = 0) THEN
    RAISE EXCEPTION 'MyInvois cannot be marked valid before LHDN confirmation';
  END IF;
  IF v_row.status = 'valid' AND p_status <> 'cancelled' THEN
    RAISE EXCEPTION 'a valid MyInvois document cannot be resubmitted';
  END IF;

  UPDATE public.ar_myinvois_submissions
  SET status = p_status,
      submission_uid = COALESCE(p_submission_uid, submission_uid),
      lhdn_uuid = COALESCE(p_uuid, lhdn_uuid),
      long_id = COALESCE(p_long_id, long_id),
      validation_url = CASE
        WHEN p_status = 'valid' THEN COALESCE(p_uuid, lhdn_uuid) || '/share/' || COALESCE(p_long_id, long_id)
        ELSE validation_url
      END,
      attempt_count = attempt_count + 1,
      last_error = p_error
  WHERE id = p_submission_id;

  INSERT INTO public.ar_myinvois_attempts (
    company_id, submission_id, attempt_number, response_payload, error_message
  ) VALUES (
    v_row.company_id, p_submission_id, v_row.attempt_count + 1, p_response, p_error
  );

  IF v_row.source_type = 'sales_invoice' THEN
    UPDATE public.sales_invoices SET myinvois_status = p_status WHERE id = v_row.source_id;
  END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.ar_customer_in_company(uuid, uuid) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ar_require_customer(uuid, uuid) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ar_tax_rate(uuid, uuid) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ar_settings_for(uuid) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ar_insert_journal_line(uuid, uuid, integer, uuid, text, numeric, numeric) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ar_apply_allocation(public.customer_receipts, numeric, numeric, uuid) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.recalculate_invoice(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.recalculate_quotation(uuid) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.configure_ar_settings(uuid, uuid, uuid, uuid, uuid, uuid, uuid, uuid, uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_customer(uuid, text, text, text, text, text, text, text, text, text, text, uuid, uuid, numeric) TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_customer(uuid, text, text, text, text, numeric) TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_customer_status(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.upsert_customer_address(uuid, text, text, text, text, text, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_customer_contact(uuid, text, text, text, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_sales_quotation(uuid, uuid, date, date, text, numeric, jsonb, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.send_quotation(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.accept_quotation(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.revise_quotation(uuid, jsonb, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.convert_quotation_to_order(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_sales_order(uuid, uuid, date, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.fulfil_sales_order_line(uuid, numeric) TO authenticated;
GRANT EXECUTE ON FUNCTION public.cancel_sales_order(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_sales_invoice(uuid, uuid, date, date, text, numeric, text, numeric, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_invoice_from_order(uuid, date, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.approve_sales_invoice(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.post_sales_invoice(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.cancel_sales_invoice(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_credit_note(uuid, date, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.post_credit_note(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_debit_note(uuid, uuid, date, jsonb, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.post_debit_note(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_customer_receipt(uuid, uuid, date, text, numeric, text, numeric) TO authenticated;
GRANT EXECUTE ON FUNCTION public.post_customer_receipt(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.allocate_customer_receipt(uuid, uuid, numeric) TO authenticated;
GRANT EXECUTE ON FUNCTION public.allocate_receipt_to_debit_note(uuid, uuid, numeric) TO authenticated;
GRANT EXECUTE ON FUNCTION public.unallocate_customer_receipt(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.cancel_customer_receipt(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_customer_refund(uuid, date, numeric) TO authenticated;
GRANT EXECUTE ON FUNCTION public.post_customer_refund(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.import_customer_opening_balances(uuid, uuid, date, text, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.post_customer_opening_balances(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.customer_statement(uuid, uuid, date, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.customer_statement_opening(uuid, uuid, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ar_aging(uuid, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ar_control_balance(uuid, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.queue_myinvois_submission(uuid, text, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.record_myinvois_result(uuid, text, text, text, text, text, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.recalculate_invoice(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.recalculate_quotation(uuid) TO authenticated;

INSERT INTO public.schema_migrations (version)
VALUES ('202612230010_phase2_ar_functions')
ON CONFLICT (version) DO NOTHING;
