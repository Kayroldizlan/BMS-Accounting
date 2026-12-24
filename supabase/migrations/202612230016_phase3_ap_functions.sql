-- Phase 3 Accounts Payable functions.
-- Journal posting reuses public.post_journal_authorized. GRN posting does not create a journal.

CREATE OR REPLACE FUNCTION public.ap_supplier_in_company(p_company_id uuid, p_supplier_id uuid)
RETURNS public.suppliers
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_supplier public.suppliers%ROWTYPE;
BEGIN
  SELECT * INTO v_supplier FROM public.suppliers WHERE id = p_supplier_id;
  IF NOT FOUND OR v_supplier.company_id <> p_company_id THEN
    RAISE EXCEPTION 'supplier does not belong to this company';
  END IF;
  RETURN v_supplier;
END;
$$;

CREATE OR REPLACE FUNCTION public.ap_require_supplier(p_company_id uuid, p_supplier_id uuid)
RETURNS public.suppliers
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_supplier public.suppliers%ROWTYPE;
BEGIN
  v_supplier := public.ap_supplier_in_company(p_company_id, p_supplier_id);
  IF v_supplier.status <> 'active' THEN
    RAISE EXCEPTION 'supplier is not active';
  END IF;
  RETURN v_supplier;
END;
$$;

CREATE OR REPLACE FUNCTION public.ap_settings_for(p_company_id uuid)
RETURNS public.ap_settings
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_settings public.ap_settings%ROWTYPE;
BEGIN
  SELECT * INTO v_settings FROM public.ap_settings WHERE company_id = p_company_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'AP account mapping is missing';
  END IF;
  RETURN v_settings;
END;
$$;

CREATE OR REPLACE FUNCTION public.ap_require_account(p_company_id uuid, p_account_id uuid)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.chart_of_accounts
    WHERE id = p_account_id AND company_id = p_company_id AND is_active AND is_postable
  ) THEN
    RAISE EXCEPTION 'account does not belong to this company';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.configure_ap_settings(
  p_company_id uuid,
  p_payable uuid,
  p_advances uuid,
  p_bank uuid,
  p_opening_equity uuid,
  p_input_tax uuid DEFAULT NULL,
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
  PERFORM public.require_permission(p_company_id, 'ap.settings.manage');
  PERFORM public.ap_require_account(p_company_id, p_payable);
  PERFORM public.ap_require_account(p_company_id, p_advances);
  PERFORM public.ap_require_account(p_company_id, p_bank);
  PERFORM public.ap_require_account(p_company_id, p_opening_equity);
  IF p_input_tax IS NOT NULL THEN PERFORM public.ap_require_account(p_company_id, p_input_tax); END IF;
  IF p_cash IS NOT NULL THEN PERFORM public.ap_require_account(p_company_id, p_cash); END IF;
  IF p_fx_gain IS NOT NULL THEN PERFORM public.ap_require_account(p_company_id, p_fx_gain); END IF;
  IF p_fx_loss IS NOT NULL THEN PERFORM public.ap_require_account(p_company_id, p_fx_loss); END IF;

  INSERT INTO public.ap_settings (
    company_id, payable_account_id, advances_account_id, bank_account_id, opening_equity_account_id,
    input_tax_account_id, cash_account_id, fx_gain_account_id, fx_loss_account_id
  ) VALUES (
    p_company_id, p_payable, p_advances, p_bank, p_opening_equity,
    p_input_tax, p_cash, p_fx_gain, p_fx_loss
  )
  ON CONFLICT (company_id) DO UPDATE SET
    payable_account_id = EXCLUDED.payable_account_id,
    advances_account_id = EXCLUDED.advances_account_id,
    bank_account_id = EXCLUDED.bank_account_id,
    opening_equity_account_id = EXCLUDED.opening_equity_account_id,
    input_tax_account_id = EXCLUDED.input_tax_account_id,
    cash_account_id = EXCLUDED.cash_account_id,
    fx_gain_account_id = EXCLUDED.fx_gain_account_id,
    fx_loss_account_id = EXCLUDED.fx_loss_account_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.set_ap_approval_threshold(
  p_company_id uuid,
  p_document_type text,
  p_threshold numeric
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  PERFORM public.require_permission(p_company_id, 'ap.settings.manage');
  IF p_threshold < 0 THEN RAISE EXCEPTION 'approval threshold cannot be negative'; END IF;
  INSERT INTO public.ap_approval_rules (company_id, document_type, threshold_amount)
  VALUES (p_company_id, p_document_type, p_threshold)
  ON CONFLICT (company_id, document_type) DO UPDATE SET threshold_amount = EXCLUDED.threshold_amount;
END;
$$;

CREATE OR REPLACE FUNCTION public.ap_requires_approval(p_company_id uuid, p_document_type text, p_amount numeric)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.ap_approval_rules
    WHERE company_id = p_company_id
      AND document_type = p_document_type
      AND p_amount >= threshold_amount
  );
$$;

CREATE OR REPLACE FUNCTION public.create_supplier(
  p_company_id uuid,
  p_code text,
  p_registered_name text,
  p_trading_name text DEFAULT NULL,
  p_registration_no text DEFAULT NULL,
  p_tin text DEFAULT NULL,
  p_currency text DEFAULT 'MYR',
  p_payment_term_days integer DEFAULT 0,
  p_credit_limit numeric DEFAULT NULL,
  p_email text DEFAULT NULL,
  p_phone text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid;
BEGIN
  PERFORM public.require_permission(p_company_id, 'ap.supplier.create');
  IF p_credit_limit IS NOT NULL AND p_credit_limit < 0 THEN
    RAISE EXCEPTION 'credit limit cannot be negative';
  END IF;
  IF p_registration_no IS NOT NULL AND length(trim(p_registration_no)) < 3 THEN
    RAISE EXCEPTION 'registration number is invalid';
  END IF;
  INSERT INTO public.suppliers (
    company_id, supplier_code, registered_name, trading_name, registration_no, tin,
    currency, payment_term_days, email, phone, created_by, updated_by
  ) VALUES (
    p_company_id, trim(p_code), trim(p_registered_name), p_trading_name, p_registration_no, p_tin,
    p_currency, COALESCE(p_payment_term_days, 0), p_email, p_phone, auth.uid(), auth.uid()
  ) RETURNING id INTO v_id;
  INSERT INTO public.supplier_credit_limits (supplier_id, company_id, credit_limit)
  VALUES (v_id, p_company_id, p_credit_limit);
  PERFORM public.write_audit(
    p_company_id, 'supplier.created', 'supplier', v_id::text, NULL,
    jsonb_build_object('code', trim(p_code), 'credit_limit', p_credit_limit)
  );
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.update_supplier(
  p_supplier_id uuid,
  p_registered_name text,
  p_email text DEFAULT NULL,
  p_phone text DEFAULT NULL,
  p_credit_limit numeric DEFAULT NULL,
  p_clear_credit_limit boolean DEFAULT false
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_supplier public.suppliers%ROWTYPE;
  v_previous numeric(20,4);
  v_next numeric(20,4);
BEGIN
  SELECT * INTO v_supplier FROM public.suppliers WHERE id = p_supplier_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'supplier not found'; END IF;
  PERFORM public.require_permission(v_supplier.company_id, 'ap.supplier.update');
  IF p_credit_limit IS NOT NULL AND p_credit_limit < 0 THEN
    RAISE EXCEPTION 'credit limit cannot be negative';
  END IF;
  SELECT credit_limit INTO v_previous
  FROM public.supplier_credit_limits
  WHERE supplier_id = p_supplier_id
  FOR UPDATE;
  UPDATE public.suppliers
  SET registered_name = trim(p_registered_name), email = p_email, phone = p_phone,
      updated_by = auth.uid(), updated_at = now()
  WHERE id = p_supplier_id;
  v_next := v_previous;
  IF p_clear_credit_limit THEN
    v_next := NULL;
    UPDATE public.supplier_credit_limits SET credit_limit = NULL WHERE supplier_id = p_supplier_id;
  ELSIF p_credit_limit IS NOT NULL THEN
    v_next := p_credit_limit;
    UPDATE public.supplier_credit_limits SET credit_limit = p_credit_limit WHERE supplier_id = p_supplier_id;
  END IF;
  IF v_previous IS DISTINCT FROM v_next THEN
    INSERT INTO public.supplier_credit_limit_history (
      company_id, supplier_id, previous_limit, new_limit, changed_by, change_source
    ) VALUES (
      v_supplier.company_id, p_supplier_id, v_previous, v_next, auth.uid(), 'supplier.update'
    );
    PERFORM public.write_audit(
      v_supplier.company_id, 'supplier.credit_limit.updated', 'supplier', p_supplier_id::text,
      jsonb_build_object('credit_limit', v_previous),
      jsonb_build_object('credit_limit', v_next, 'change_source', 'supplier.update')
    );
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.set_supplier_status(p_supplier_id uuid, p_status text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_supplier public.suppliers%ROWTYPE;
BEGIN
  SELECT * INTO v_supplier FROM public.suppliers WHERE id = p_supplier_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'supplier not found'; END IF;
  PERFORM public.require_permission(v_supplier.company_id, 'ap.supplier.deactivate');
  IF p_status NOT IN ('active', 'inactive') THEN RAISE EXCEPTION 'supplier status is invalid'; END IF;
  UPDATE public.suppliers SET status = p_status, updated_by = auth.uid(), updated_at = now() WHERE id = p_supplier_id;
  PERFORM public.write_audit(
    v_supplier.company_id, 'supplier.status', 'supplier', p_supplier_id::text,
    jsonb_build_object('status', v_supplier.status), jsonb_build_object('status', p_status)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.upsert_supplier_bank_account(
  p_supplier_id uuid,
  p_bank_name text,
  p_account_name text,
  p_account_number text,
  p_swift_code text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_supplier public.suppliers%ROWTYPE;
  v_id uuid;
BEGIN
  SELECT * INTO v_supplier FROM public.suppliers WHERE id = p_supplier_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'supplier not found'; END IF;
  PERFORM public.require_permission(v_supplier.company_id, 'ap.bank_details.update');
  INSERT INTO public.supplier_bank_accounts (
    company_id, supplier_id, bank_name, account_name, account_number, swift_code
  ) VALUES (
    v_supplier.company_id, p_supplier_id, trim(p_bank_name), trim(p_account_name), trim(p_account_number), p_swift_code
  )
  ON CONFLICT (supplier_id, account_number) DO UPDATE SET
    bank_name = EXCLUDED.bank_name,
    account_name = EXCLUDED.account_name,
    swift_code = EXCLUDED.swift_code
  RETURNING id INTO v_id;
  PERFORM public.write_audit(
    v_supplier.company_id, 'supplier.bank_details.updated', 'supplier', p_supplier_id::text, NULL,
    jsonb_build_object('bank_account_id', v_id)
  );
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.ap_credit_exposure(p_supplier_id uuid)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_bills numeric(20,4);
  v_debits numeric(20,4);
  v_advances numeric(20,4);
BEGIN
  SELECT COALESCE(sum(round(outstanding_amount * exchange_rate, 4)), 0) INTO v_bills
  FROM public.supplier_bills
  WHERE supplier_id = p_supplier_id
    AND status IN ('posted', 'partially_paid', 'overdue', 'paid')
    AND outstanding_amount > 0;
  SELECT COALESCE(sum(round(outstanding_amount * exchange_rate, 4)), 0) INTO v_debits
  FROM public.supplier_adjustments
  WHERE supplier_id = p_supplier_id
    AND adjustment_type = 'supplier_debit_note'
    AND status = 'posted'
    AND bill_id IS NULL
    AND outstanding_amount > 0;
  SELECT COALESCE(sum(round(unallocated_amount * exchange_rate, 4)), 0) INTO v_advances
  FROM public.supplier_payments
  WHERE supplier_id = p_supplier_id AND status = 'posted' AND unallocated_amount > 0;
  RETURN v_bills + v_debits - v_advances;
END;
$$;

CREATE OR REPLACE FUNCTION public.assert_supplier_credit(p_company_id uuid, p_supplier_id uuid, p_additional numeric)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_limit numeric(20,4);
BEGIN
  SELECT credit_limit INTO v_limit
  FROM public.supplier_credit_limits
  WHERE supplier_id = p_supplier_id AND company_id = p_company_id
  FOR UPDATE;
  IF v_limit IS NULL THEN RETURN; END IF;
  IF public.ap_credit_exposure(p_supplier_id) + COALESCE(p_additional, 0) > v_limit THEN
    RAISE EXCEPTION 'supplier bill exceeds the supplier credit limit';
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_purchase_requisition(
  p_company_id uuid,
  p_requested_date date,
  p_lines jsonb,
  p_department text DEFAULT NULL,
  p_required_date date DEFAULT NULL,
  p_description text DEFAULT NULL,
  p_cost_centre text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid;
  v_item jsonb;
  v_line integer := 0;
  v_amount numeric(20,4);
  v_total numeric(20,4) := 0;
BEGIN
  PERFORM public.require_permission(p_company_id, 'ap.requisition.create');
  IF jsonb_typeof(p_lines) <> 'array' OR jsonb_array_length(p_lines) < 1 THEN
    RAISE EXCEPTION 'requisition requires at least one line';
  END IF;
  INSERT INTO public.purchase_requisitions (
    company_id, requester_id, department, requested_date, required_date, description, cost_centre
  ) VALUES (
    p_company_id, auth.uid(), p_department, p_requested_date, p_required_date, p_description, p_cost_centre
  ) RETURNING id INTO v_id;
  FOR v_item IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
    v_line := v_line + 1;
    v_amount := round((v_item ->> 'quantity')::numeric * (v_item ->> 'estimated_unit_price')::numeric, 4);
    INSERT INTO public.purchase_requisition_lines (
      company_id, requisition_id, line_number, description, quantity, unit_of_measure,
      estimated_unit_price, estimated_amount
    ) VALUES (
      p_company_id, v_id, v_line, v_item ->> 'description', (v_item ->> 'quantity')::numeric,
      COALESCE(v_item ->> 'unit_of_measure', 'unit'), (v_item ->> 'estimated_unit_price')::numeric, v_amount
    );
    v_total := v_total + v_amount;
  END LOOP;
  UPDATE public.purchase_requisitions SET estimated_amount = v_total WHERE id = v_id;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.submit_purchase_requisition(p_requisition_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_req public.purchase_requisitions%ROWTYPE;
BEGIN
  SELECT * INTO v_req FROM public.purchase_requisitions WHERE id = p_requisition_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'requisition not found'; END IF;
  PERFORM public.require_permission(v_req.company_id, 'ap.requisition.submit');
  IF v_req.status <> 'draft' THEN RAISE EXCEPTION 'only a draft requisition can be submitted'; END IF;
  UPDATE public.purchase_requisitions
  SET status = CASE
    WHEN public.ap_requires_approval(v_req.company_id, 'purchase_requisition', v_req.estimated_amount) THEN 'pending_approval'
    ELSE 'submitted'
  END,
  requisition_number = COALESCE(requisition_number, public.next_document_number(v_req.company_id, 'purchase_requisition', 'PR-'))
  WHERE id = p_requisition_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.approve_purchase_requisition(p_requisition_id uuid, p_approve boolean, p_reason text DEFAULT NULL)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_req public.purchase_requisitions%ROWTYPE;
BEGIN
  SELECT * INTO v_req FROM public.purchase_requisitions WHERE id = p_requisition_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'requisition not found'; END IF;
  PERFORM public.require_permission(v_req.company_id, 'ap.requisition.approve');
  IF v_req.status NOT IN ('submitted', 'pending_approval') THEN
    RAISE EXCEPTION 'requisition is not awaiting approval';
  END IF;
  INSERT INTO public.purchase_requisition_approvals (company_id, requisition_id, decision, reason, decided_by)
  VALUES (v_req.company_id, p_requisition_id, CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END, p_reason, auth.uid());
  UPDATE public.purchase_requisitions
  SET status = CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END
  WHERE id = p_requisition_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_purchase_order(
  p_company_id uuid,
  p_supplier_id uuid,
  p_order_date date,
  p_lines jsonb,
  p_currency text DEFAULT 'MYR',
  p_exchange_rate numeric DEFAULT 1,
  p_requisition_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid;
  v_item jsonb;
  v_line integer := 0;
  v_supplier public.suppliers%ROWTYPE;
  v_net numeric(20,4);
  v_subtotal numeric(20,4) := 0;
BEGIN
  PERFORM public.require_permission(p_company_id, 'ap.po.create');
  v_supplier := public.ap_require_supplier(p_company_id, p_supplier_id);
  IF p_currency <> 'MYR' AND COALESCE(p_exchange_rate, 1) = 1 THEN
    RAISE EXCEPTION 'foreign currency purchase order requires an exchange rate';
  END IF;
  INSERT INTO public.purchase_orders (
    company_id, supplier_id, requisition_id, order_date, currency, exchange_rate, payment_term_days, created_by
  ) VALUES (
    p_company_id, p_supplier_id, p_requisition_id, p_order_date, p_currency, COALESCE(p_exchange_rate, 1),
    v_supplier.payment_term_days, auth.uid()
  ) RETURNING id INTO v_id;
  FOR v_item IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
    v_line := v_line + 1;
    v_net := round((v_item ->> 'quantity')::numeric * (v_item ->> 'unit_price')::numeric, 4)
      - COALESCE((v_item ->> 'discount_amount')::numeric, 0);
    INSERT INTO public.purchase_order_lines (
      company_id, purchase_order_id, requisition_line_id, line_number, description, quantity, unit_price, discount_amount, tax_code_id
    ) VALUES (
      p_company_id, v_id, NULLIF(v_item ->> 'requisition_line_id', '')::uuid, v_line, v_item ->> 'description',
      (v_item ->> 'quantity')::numeric, (v_item ->> 'unit_price')::numeric,
      COALESCE((v_item ->> 'discount_amount')::numeric, 0), NULLIF(v_item ->> 'tax_code_id', '')::uuid
    );
    v_subtotal := v_subtotal + v_net;
  END LOOP;
  UPDATE public.purchase_orders SET subtotal = v_subtotal, total = v_subtotal WHERE id = v_id;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.approve_purchase_order(p_purchase_order_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_po public.purchase_orders%ROWTYPE;
BEGIN
  SELECT * INTO v_po FROM public.purchase_orders WHERE id = p_purchase_order_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'purchase order not found'; END IF;
  PERFORM public.require_permission(v_po.company_id, 'ap.po.approve');
  IF v_po.status NOT IN ('draft', 'submitted', 'pending_approval') THEN
    RAISE EXCEPTION 'purchase order cannot be approved';
  END IF;
  PERFORM public.ap_require_supplier(v_po.company_id, v_po.supplier_id);
  INSERT INTO public.purchase_order_approvals (company_id, purchase_order_id, decision, decided_by)
  VALUES (v_po.company_id, p_purchase_order_id, 'approved', auth.uid());
  UPDATE public.purchase_orders
  SET status = 'approved',
      po_number = COALESCE(po_number, public.next_document_number(v_po.company_id, 'purchase_order', 'PO-'))
  WHERE id = p_purchase_order_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.send_purchase_order(p_purchase_order_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_po public.purchase_orders%ROWTYPE;
BEGIN
  SELECT * INTO v_po FROM public.purchase_orders WHERE id = p_purchase_order_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'purchase order not found'; END IF;
  PERFORM public.require_permission(v_po.company_id, 'ap.po.approve');
  IF v_po.status <> 'approved' THEN RAISE EXCEPTION 'only an approved purchase order can be sent'; END IF;
  UPDATE public.purchase_orders SET status = 'sent' WHERE id = p_purchase_order_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.refresh_purchase_order_status(p_purchase_order_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_ordered numeric(20,4);
  v_received numeric(20,4);
  v_invoiced numeric(20,4);
  v_status text;
BEGIN
  SELECT COALESCE(sum(quantity - cancelled_quantity), 0), COALESCE(sum(received_quantity), 0), COALESCE(sum(invoiced_quantity), 0)
    INTO v_ordered, v_received, v_invoiced
  FROM public.purchase_order_lines WHERE purchase_order_id = p_purchase_order_id;
  SELECT status INTO v_status FROM public.purchase_orders WHERE id = p_purchase_order_id;
  IF v_status IN ('cancelled', 'closed', 'draft', 'submitted', 'pending_approval') THEN RETURN; END IF;
  UPDATE public.purchase_orders SET status = CASE
    WHEN v_invoiced > 0 AND v_invoiced >= v_ordered THEN 'fully_invoiced'
    WHEN v_invoiced > 0 THEN 'partially_invoiced'
    WHEN v_received >= v_ordered AND v_ordered > 0 THEN 'fully_received'
    WHEN v_received > 0 THEN 'partially_received'
    WHEN v_status = 'approved' THEN 'approved'
    ELSE 'sent'
  END
  WHERE id = p_purchase_order_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_goods_received_note(
  p_purchase_order_id uuid,
  p_receipt_date date,
  p_lines jsonb,
  p_delivery_order_reference text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_po public.purchase_orders%ROWTYPE;
  v_id uuid;
  v_item jsonb;
  v_line public.purchase_order_lines%ROWTYPE;
BEGIN
  SELECT * INTO v_po FROM public.purchase_orders WHERE id = p_purchase_order_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'purchase order not found'; END IF;
  PERFORM public.require_permission(v_po.company_id, 'ap.grn.create');
  IF v_po.status NOT IN ('approved', 'sent', 'partially_received', 'partially_invoiced') THEN
    RAISE EXCEPTION 'purchase order is not open for receipt';
  END IF;
  INSERT INTO public.goods_received_notes (
    company_id, purchase_order_id, supplier_id, receipt_date, delivery_order_reference, received_by
  ) VALUES (
    v_po.company_id, v_po.id, v_po.supplier_id, p_receipt_date, p_delivery_order_reference, auth.uid()
  ) RETURNING id INTO v_id;
  FOR v_item IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
    SELECT * INTO v_line FROM public.purchase_order_lines WHERE id = (v_item ->> 'purchase_order_line_id')::uuid;
    IF NOT FOUND OR v_line.purchase_order_id <> p_purchase_order_id THEN
      RAISE EXCEPTION 'purchase order line does not belong to this order';
    END IF;
    INSERT INTO public.goods_received_note_lines (
      company_id, grn_id, purchase_order_line_id, ordered_quantity, previously_received_quantity,
      received_quantity, accepted_quantity, rejected_quantity, rejection_reason
    ) VALUES (
      v_po.company_id, v_id, v_line.id, v_line.quantity, v_line.received_quantity,
      (v_item ->> 'received_quantity')::numeric,
      (v_item ->> 'accepted_quantity')::numeric,
      COALESCE((v_item ->> 'rejected_quantity')::numeric, 0),
      v_item ->> 'rejection_reason'
    );
  END LOOP;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.post_goods_received_note_result(
  p_grn_id uuid,
  p_idempotency_key text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
DECLARE
  v_grn public.goods_received_notes%ROWTYPE;
  v_existing public.goods_received_notes%ROWTYPE;
  v_line record;
  v_po_line public.purchase_order_lines%ROWTYPE;
  v_remaining numeric(20,4);
  v_key text;
  v_hash text;
BEGIN
  v_key := NULLIF(trim(COALESCE(p_idempotency_key, '')), '');
  SELECT * INTO v_grn FROM public.goods_received_notes WHERE id = p_grn_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'goods received note not found'; END IF;
  PERFORM public.require_permission(v_grn.company_id, 'ap.grn.post');
  v_hash := encode(digest(p_grn_id::text, 'sha256'), 'hex');
  IF v_key IS NOT NULL THEN
    PERFORM pg_advisory_xact_lock(hashtext(v_grn.company_id::text), hashtext('grn:' || v_key));
    SELECT * INTO v_existing FROM public.goods_received_notes
    WHERE company_id = v_grn.company_id AND idempotency_key = v_key FOR UPDATE;
    IF FOUND THEN
      IF v_existing.id = p_grn_id AND v_existing.status = 'posted' THEN
        RETURN jsonb_build_object('outcome', 'replayed', 'id', v_existing.id, 'status', v_existing.status);
      END IF;
      RETURN jsonb_build_object('outcome', 'conflict', 'id', v_existing.id, 'status', v_existing.status, 'reason', 'goods receipt idempotency conflict');
    END IF;
  END IF;
  IF v_grn.status <> 'draft' THEN
    RETURN jsonb_build_object('outcome', 'conflict', 'id', v_grn.id, 'status', v_grn.status, 'reason', 'goods received note is already posted');
  END IF;

  PERFORM 1 FROM public.purchase_orders WHERE id = v_grn.purchase_order_id FOR UPDATE;
  FOR v_line IN SELECT * FROM public.goods_received_note_lines WHERE grn_id = p_grn_id LOOP
    SELECT * INTO v_po_line FROM public.purchase_order_lines WHERE id = v_line.purchase_order_line_id FOR UPDATE;
    v_remaining := v_po_line.quantity - v_po_line.cancelled_quantity - v_po_line.received_quantity;
    IF v_line.accepted_quantity > v_remaining AND NOT public.has_permission(v_grn.company_id, 'ap.grn.over_receive') THEN
      RAISE EXCEPTION 'receipt exceeds the remaining purchase order quantity';
    END IF;
    UPDATE public.purchase_order_lines
    SET received_quantity = received_quantity + v_line.accepted_quantity
    WHERE id = v_po_line.id;
  END LOOP;

  UPDATE public.goods_received_notes
  SET status = 'posted',
      grn_number = public.next_document_number(v_grn.company_id, 'goods_received_note', 'GRN-'),
      idempotency_key = v_key,
      request_hash = v_hash
  WHERE id = p_grn_id AND status = 'draft';
  PERFORM public.refresh_purchase_order_status(v_grn.purchase_order_id);
  PERFORM public.write_audit(
    v_grn.company_id, 'grn.posted', 'goods_received_note', p_grn_id::text, NULL,
    jsonb_build_object('purchase_order_id', v_grn.purchase_order_id)
  );
  RETURN jsonb_build_object('outcome', 'posted', 'id', p_grn_id, 'status', 'posted');
END;
$$;

CREATE OR REPLACE FUNCTION public.reverse_goods_received_note(p_grn_id uuid, p_reason text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_grn public.goods_received_notes%ROWTYPE;
  v_line record;
  v_po_line public.purchase_order_lines%ROWTYPE;
BEGIN
  SELECT * INTO v_grn FROM public.goods_received_notes WHERE id = p_grn_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'goods received note not found'; END IF;
  PERFORM public.require_permission(v_grn.company_id, 'ap.grn.reverse');
  IF v_grn.status <> 'posted' THEN RAISE EXCEPTION 'only a posted goods received note can be reversed'; END IF;
  IF p_reason IS NULL OR length(trim(p_reason)) = 0 THEN RAISE EXCEPTION 'goods receipt reversal reason is required'; END IF;
  PERFORM 1 FROM public.purchase_orders WHERE id = v_grn.purchase_order_id FOR UPDATE;
  FOR v_line IN SELECT * FROM public.goods_received_note_lines WHERE grn_id = p_grn_id LOOP
    SELECT * INTO v_po_line FROM public.purchase_order_lines WHERE id = v_line.purchase_order_line_id FOR UPDATE;
    IF v_po_line.received_quantity - v_line.accepted_quantity < v_po_line.invoiced_quantity THEN
      RAISE EXCEPTION 'goods receipt cannot be reversed below the invoiced quantity';
    END IF;
    UPDATE public.purchase_order_lines
    SET received_quantity = received_quantity - v_line.accepted_quantity
    WHERE id = v_po_line.id;
  END LOOP;
  UPDATE public.goods_received_notes SET status = 'reversed' WHERE id = p_grn_id;
  PERFORM public.refresh_purchase_order_status(v_grn.purchase_order_id);
  PERFORM public.write_audit(
    v_grn.company_id, 'grn.reversed', 'goods_received_note', p_grn_id::text, NULL,
    jsonb_build_object('reason', trim(p_reason))
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.recalculate_supplier_bill(p_bill_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_bill public.supplier_bills%ROWTYPE;
  v_line record;
  v_rate numeric(9,6);
  v_net numeric(20,4);
  v_tax numeric(20,4);
  v_total numeric(20,4);
  v_subtotal numeric(20,4) := 0;
  v_tax_total numeric(20,4) := 0;
BEGIN
  SELECT * INTO v_bill FROM public.supplier_bills WHERE id = p_bill_id FOR UPDATE;
  IF v_bill.status NOT IN ('draft', 'submitted', 'pending_approval', 'approved') THEN
    RAISE EXCEPTION 'posted supplier bills cannot be recalculated';
  END IF;
  FOR v_line IN SELECT * FROM public.supplier_bill_lines WHERE bill_id = p_bill_id LOOP
    v_rate := public.ar_tax_rate(v_bill.company_id, v_line.tax_code_id);
    SELECT a.line_net, a.tax_amount, a.line_total INTO v_net, v_tax, v_total
    FROM public.ar_line_amounts(v_line.quantity, v_line.unit_price, v_line.discount_amount, v_rate, v_bill.price_mode) a;
    UPDATE public.supplier_bill_lines
    SET line_net = v_net, tax_amount = v_tax, line_total = v_total
    WHERE id = v_line.id;
    v_subtotal := v_subtotal + v_net;
    v_tax_total := v_tax_total + v_tax;
  END LOOP;
  UPDATE public.supplier_bills
  SET subtotal = v_subtotal, tax_total = v_tax_total, total = v_subtotal + v_tax_total,
      functional_total = round((v_subtotal + v_tax_total) * exchange_rate, 4)
  WHERE id = p_bill_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_supplier_bill(
  p_company_id uuid,
  p_supplier_id uuid,
  p_supplier_invoice_number text,
  p_invoice_date date,
  p_received_date date,
  p_due_date date,
  p_lines jsonb,
  p_currency text DEFAULT 'MYR',
  p_exchange_rate numeric DEFAULT 1,
  p_price_mode text DEFAULT 'exclusive',
  p_purchase_order_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid;
  v_item jsonb;
  v_line integer := 0;
BEGIN
  PERFORM public.require_permission(p_company_id, 'ap.bill.create');
  PERFORM public.ap_require_supplier(p_company_id, p_supplier_id);
  IF p_currency <> 'MYR' AND COALESCE(p_exchange_rate, 1) = 1 THEN
    RAISE EXCEPTION 'foreign currency supplier bill requires an exchange rate';
  END IF;
  INSERT INTO public.supplier_bills (
    company_id, supplier_id, supplier_invoice_number, supplier_invoice_date, received_date, due_date,
    currency, exchange_rate, price_mode, purchase_order_id, created_by
  ) VALUES (
    p_company_id, p_supplier_id, trim(p_supplier_invoice_number), p_invoice_date, p_received_date, p_due_date,
    p_currency, COALESCE(p_exchange_rate, 1), p_price_mode, p_purchase_order_id, auth.uid()
  ) RETURNING id INTO v_id;
  FOR v_item IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
    v_line := v_line + 1;
    PERFORM public.ap_require_account(p_company_id, (v_item ->> 'expense_account_id')::uuid);
    INSERT INTO public.supplier_bill_lines (
      company_id, bill_id, purchase_order_line_id, line_number, description, quantity, unit_price,
      discount_amount, tax_code_id, expense_account_id, cost_centre
    ) VALUES (
      p_company_id, v_id, NULLIF(v_item ->> 'purchase_order_line_id', '')::uuid, v_line, v_item ->> 'description',
      (v_item ->> 'quantity')::numeric, (v_item ->> 'unit_price')::numeric,
      COALESCE((v_item ->> 'discount_amount')::numeric, 0), NULLIF(v_item ->> 'tax_code_id', '')::uuid,
      (v_item ->> 'expense_account_id')::uuid, v_item ->> 'cost_centre'
    );
  END LOOP;
  PERFORM public.recalculate_supplier_bill(v_id);
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.approve_supplier_bill_duplicate(p_bill_id uuid, p_reason text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_bill public.supplier_bills%ROWTYPE;
BEGIN
  SELECT * INTO v_bill FROM public.supplier_bills WHERE id = p_bill_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'supplier bill not found'; END IF;
  PERFORM public.require_permission(v_bill.company_id, 'ap.bill.approve');
  IF p_reason IS NULL OR length(trim(p_reason)) = 0 THEN
    RAISE EXCEPTION 'duplicate invoice override reason is required';
  END IF;
  UPDATE public.supplier_bills
  SET duplicate_override = true, duplicate_override_reason = trim(p_reason)
  WHERE id = p_bill_id;
  PERFORM public.write_audit(
    v_bill.company_id, 'supplier_bill.duplicate_override', 'supplier_bill', p_bill_id::text, NULL,
    jsonb_build_object('reason', trim(p_reason), 'supplier_invoice_number', v_bill.supplier_invoice_number)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.post_supplier_bill_result(p_bill_id uuid, p_idempotency_key text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
DECLARE
  v_bill public.supplier_bills%ROWTYPE;
  v_existing public.supplier_bills%ROWTYPE;
  v_settings public.ap_settings%ROWTYPE;
  v_journal_id uuid;
  v_number text;
  v_line integer := 1;
  v_item record;
  v_key text;
  v_hash text;
  v_po_line public.purchase_order_lines%ROWTYPE;
BEGIN
  v_key := NULLIF(trim(COALESCE(p_idempotency_key, '')), '');
  SELECT * INTO v_bill FROM public.supplier_bills WHERE id = p_bill_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'supplier bill not found'; END IF;
  PERFORM public.require_permission(v_bill.company_id, 'ap.bill.post');
  v_hash := encode(digest(p_bill_id::text || '|' || v_bill.total::text, 'sha256'), 'hex');
  IF v_key IS NOT NULL THEN
    PERFORM pg_advisory_xact_lock(hashtext(v_bill.company_id::text), hashtext('bill:' || v_key));
    SELECT * INTO v_existing FROM public.supplier_bills
    WHERE company_id = v_bill.company_id AND idempotency_key = v_key FOR UPDATE;
    IF FOUND THEN
      IF v_existing.id = p_bill_id AND v_existing.status IN ('posted', 'partially_paid', 'paid') THEN
        RETURN jsonb_build_object('outcome', 'replayed', 'id', v_existing.id, 'journal_id', v_existing.journal_id, 'status', v_existing.status);
      END IF;
      RETURN jsonb_build_object('outcome', 'conflict', 'id', v_existing.id, 'reason', 'supplier bill idempotency conflict');
    END IF;
  END IF;
  IF v_bill.journal_id IS NOT NULL OR v_bill.status IN ('posted', 'partially_paid', 'paid', 'voided') THEN
    RETURN jsonb_build_object('outcome', 'conflict', 'id', v_bill.id, 'reason', 'supplier bill is already posted');
  END IF;
  IF v_bill.is_opening THEN RAISE EXCEPTION 'opening bills are posted with supplier opening balances'; END IF;
  PERFORM public.ap_require_supplier(v_bill.company_id, v_bill.supplier_id);
  PERFORM public.recalculate_supplier_bill(p_bill_id);
  SELECT * INTO v_bill FROM public.supplier_bills WHERE id = p_bill_id;
  IF EXISTS (
    SELECT 1 FROM public.supplier_bills
    WHERE company_id = v_bill.company_id
      AND supplier_id = v_bill.supplier_id
      AND supplier_invoice_number = v_bill.supplier_invoice_number
      AND id <> v_bill.id
      AND status <> 'voided'
  ) AND NOT v_bill.duplicate_override THEN
    RETURN jsonb_build_object(
      'outcome', 'rejected',
      'id', v_bill.id,
      'reason', 'possible duplicate supplier invoice',
      'supplier_invoice_number', v_bill.supplier_invoice_number
    );
  END IF;
  PERFORM public.assert_supplier_credit(v_bill.company_id, v_bill.supplier_id, v_bill.functional_total);
  v_settings := public.ap_settings_for(v_bill.company_id);
  IF v_bill.tax_total > 0 AND v_settings.input_tax_account_id IS NULL THEN
    RAISE EXCEPTION 'input tax account mapping is missing';
  END IF;

  IF v_bill.purchase_order_id IS NOT NULL THEN
    PERFORM 1 FROM public.purchase_orders WHERE id = v_bill.purchase_order_id FOR UPDATE;
    FOR v_item IN SELECT * FROM public.supplier_bill_lines WHERE bill_id = p_bill_id LOOP
      IF v_item.purchase_order_line_id IS NULL THEN
        RAISE EXCEPTION 'purchase order bill line is missing the order line';
      END IF;
      SELECT * INTO v_po_line FROM public.purchase_order_lines WHERE id = v_item.purchase_order_line_id FOR UPDATE;
      IF v_po_line.invoiced_quantity + v_item.quantity > v_po_line.received_quantity THEN
        RAISE EXCEPTION 'bill quantity exceeds the received quantity';
      END IF;
      UPDATE public.purchase_order_lines
      SET invoiced_quantity = invoiced_quantity + v_item.quantity
      WHERE id = v_po_line.id;
    END LOOP;
  END IF;

  v_number := public.next_document_number(v_bill.company_id, 'supplier_bill', 'BILL-');
  INSERT INTO public.journal_entries (company_id, journal_date, description, source_type, source_id, status, created_by)
  VALUES (v_bill.company_id, v_bill.supplier_invoice_date, 'Supplier bill ' || v_number, 'supplier_bill', v_bill.id, 'draft', auth.uid())
  RETURNING id INTO v_journal_id;

  FOR v_item IN
    SELECT expense_account_id, sum(round(line_net * v_bill.exchange_rate, 4)) AS functional_net
    FROM public.supplier_bill_lines WHERE bill_id = p_bill_id
    GROUP BY expense_account_id
  LOOP
    v_line := public.ar_insert_journal_line(
      v_bill.company_id, v_journal_id, v_line, v_item.expense_account_id, 'Supplier bill expense', v_item.functional_net, 0
    );
  END LOOP;
  IF v_bill.tax_total > 0 THEN
    v_line := public.ar_insert_journal_line(
      v_bill.company_id, v_journal_id, v_line, v_settings.input_tax_account_id, 'Recoverable input tax',
      v_bill.functional_total - (
        SELECT COALESCE(sum(round(line_net * v_bill.exchange_rate, 4)), 0)
        FROM public.supplier_bill_lines WHERE bill_id = p_bill_id
      ), 0
    );
  END IF;
  PERFORM public.ar_insert_journal_line(
    v_bill.company_id, v_journal_id, v_line, v_settings.payable_account_id, 'Accounts payable', 0, v_bill.functional_total
  );
  PERFORM public.post_journal_authorized(v_journal_id, 'ap.bill.post', 'supplier_bill');

  UPDATE public.supplier_bills
  SET status = 'posted', bill_number = v_number, journal_id = v_journal_id, outstanding_amount = total,
      posted_by = auth.uid(), posted_at = now(), idempotency_key = v_key, request_hash = v_hash
  WHERE id = p_bill_id AND status IN ('draft', 'submitted', 'pending_approval', 'approved');
  IF NOT FOUND THEN RAISE EXCEPTION 'supplier bill is already posted'; END IF;
  IF v_bill.purchase_order_id IS NOT NULL THEN
    PERFORM public.refresh_purchase_order_status(v_bill.purchase_order_id);
  END IF;
  PERFORM public.write_audit(
    v_bill.company_id, 'supplier_bill.posted', 'supplier_bill', p_bill_id::text, NULL,
    jsonb_build_object('bill_number', v_number, 'journal_id', v_journal_id)
  );
  RETURN jsonb_build_object('outcome', 'posted', 'id', p_bill_id, 'journal_id', v_journal_id, 'status', 'posted');
END;
$$;

CREATE OR REPLACE FUNCTION public.create_supplier_adjustment(
  p_company_id uuid,
  p_supplier_id uuid,
  p_adjustment_type text,
  p_adjustment_date date,
  p_lines jsonb,
  p_bill_id uuid DEFAULT NULL,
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
  v_item jsonb;
  v_total numeric(20,4) := 0;
  v_tax numeric(20,4) := 0;
BEGIN
  PERFORM public.require_permission(p_company_id, 'ap.adjustment.create');
  PERFORM public.ap_require_supplier(p_company_id, p_supplier_id);
  IF p_adjustment_type NOT IN ('supplier_credit_note', 'supplier_debit_note') THEN
    RAISE EXCEPTION 'adjustment type is invalid';
  END IF;
  INSERT INTO public.supplier_adjustments (
    company_id, supplier_id, bill_id, adjustment_type, adjustment_date, currency, exchange_rate, created_by
  ) VALUES (
    p_company_id, p_supplier_id, p_bill_id, p_adjustment_type, p_adjustment_date, p_currency, COALESCE(p_exchange_rate, 1), auth.uid()
  ) RETURNING id INTO v_id;
  FOR v_item IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
    PERFORM public.ap_require_account(p_company_id, (v_item ->> 'expense_account_id')::uuid);
    INSERT INTO public.supplier_adjustment_lines (company_id, adjustment_id, description, amount, tax_amount, expense_account_id)
    VALUES (
      p_company_id, v_id, v_item ->> 'description', (v_item ->> 'amount')::numeric,
      COALESCE((v_item ->> 'tax_amount')::numeric, 0), (v_item ->> 'expense_account_id')::uuid
    );
    v_total := v_total + (v_item ->> 'amount')::numeric;
    v_tax := v_tax + COALESCE((v_item ->> 'tax_amount')::numeric, 0);
  END LOOP;
  UPDATE public.supplier_adjustments SET total = v_total, tax_total = v_tax WHERE id = v_id;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.post_supplier_adjustment_result(p_adjustment_id uuid, p_idempotency_key text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_note public.supplier_adjustments%ROWTYPE;
  v_bill public.supplier_bills%ROWTYPE;
  v_settings public.ap_settings%ROWTYPE;
  v_journal_id uuid;
  v_number text;
  v_line integer := 1;
  v_item record;
  v_functional numeric(20,4);
  v_tax_functional numeric(20,4);
  v_source text;
  v_permission text := 'ap.adjustment.post';
  v_key text;
BEGIN
  v_key := NULLIF(trim(COALESCE(p_idempotency_key, '')), '');
  SELECT * INTO v_note FROM public.supplier_adjustments WHERE id = p_adjustment_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'supplier adjustment not found'; END IF;
  PERFORM public.require_permission(v_note.company_id, v_permission);
  IF v_key IS NOT NULL THEN
    PERFORM pg_advisory_xact_lock(hashtext(v_note.company_id::text), hashtext('adj:' || v_key));
    IF EXISTS (
      SELECT 1 FROM public.supplier_adjustments
      WHERE company_id = v_note.company_id AND idempotency_key = v_key AND id <> p_adjustment_id
    ) THEN
      RETURN jsonb_build_object('outcome', 'conflict', 'id', p_adjustment_id, 'reason', 'supplier adjustment idempotency conflict');
    END IF;
    IF v_note.status = 'posted' AND v_note.idempotency_key = v_key THEN
      RETURN jsonb_build_object('outcome', 'replayed', 'id', v_note.id, 'journal_id', v_note.journal_id, 'status', 'posted');
    END IF;
  END IF;
  IF v_note.status <> 'draft' THEN
    RETURN jsonb_build_object('outcome', 'conflict', 'id', v_note.id, 'reason', 'supplier adjustment is already posted');
  END IF;
  IF v_note.bill_id IS NOT NULL THEN
    SELECT * INTO v_bill FROM public.supplier_bills WHERE id = v_note.bill_id FOR UPDATE;
    IF v_bill.company_id <> v_note.company_id OR v_bill.supplier_id <> v_note.supplier_id THEN
      RAISE EXCEPTION 'adjustment and bill must belong to the same supplier and company';
    END IF;
    IF v_note.adjustment_type = 'supplier_credit_note' AND v_note.total > v_bill.outstanding_amount THEN
      RAISE EXCEPTION 'credit note exceeds the remaining bill balance';
    END IF;
  END IF;
  v_settings := public.ap_settings_for(v_note.company_id);
  v_functional := round(v_note.total * v_note.exchange_rate, 4);
  v_tax_functional := round(v_note.tax_total * v_note.exchange_rate, 4);
  v_source := CASE WHEN v_note.adjustment_type = 'supplier_credit_note' THEN 'supplier_credit_note' ELSE 'supplier_debit_note' END;
  v_number := public.next_document_number(
    v_note.company_id,
    v_source,
    CASE WHEN v_note.adjustment_type = 'supplier_credit_note' THEN 'SCN-' ELSE 'SDN-' END
  );
  INSERT INTO public.journal_entries (company_id, journal_date, description, source_type, source_id, status, created_by)
  VALUES (v_note.company_id, v_note.adjustment_date, 'Supplier adjustment ' || v_number, v_source, v_note.id, 'draft', auth.uid())
  RETURNING id INTO v_journal_id;

  IF v_note.adjustment_type = 'supplier_credit_note' THEN
    v_line := public.ar_insert_journal_line(v_note.company_id, v_journal_id, v_line, v_settings.payable_account_id, 'Accounts payable', v_functional, 0);
    FOR v_item IN SELECT * FROM public.supplier_adjustment_lines WHERE adjustment_id = p_adjustment_id LOOP
      v_line := public.ar_insert_journal_line(
        v_note.company_id, v_journal_id, v_line, v_item.expense_account_id, 'Supplier credit note',
        0, round((v_item.amount - v_item.tax_amount) * v_note.exchange_rate, 4)
      );
    END LOOP;
    IF v_tax_functional > 0 THEN
      PERFORM public.ar_insert_journal_line(v_note.company_id, v_journal_id, v_line, v_settings.input_tax_account_id, 'Input tax reversal', 0, v_tax_functional);
    END IF;
  ELSE
    FOR v_item IN SELECT * FROM public.supplier_adjustment_lines WHERE adjustment_id = p_adjustment_id LOOP
      v_line := public.ar_insert_journal_line(
        v_note.company_id, v_journal_id, v_line, v_item.expense_account_id, 'Supplier debit note',
        round((v_item.amount - v_item.tax_amount) * v_note.exchange_rate, 4), 0
      );
    END LOOP;
    IF v_tax_functional > 0 THEN
      v_line := public.ar_insert_journal_line(v_note.company_id, v_journal_id, v_line, v_settings.input_tax_account_id, 'Recoverable input tax', v_tax_functional, 0);
    END IF;
    PERFORM public.ar_insert_journal_line(v_note.company_id, v_journal_id, v_line, v_settings.payable_account_id, 'Accounts payable', 0, v_functional);
    PERFORM public.assert_supplier_credit(v_note.company_id, v_note.supplier_id, v_functional);
  END IF;

  PERFORM public.post_journal_authorized(v_journal_id, v_permission, v_source);
  UPDATE public.supplier_adjustments
  SET status = 'posted', adjustment_number = v_number, journal_id = v_journal_id,
      outstanding_amount = CASE WHEN adjustment_type = 'supplier_debit_note' AND bill_id IS NULL THEN total ELSE 0 END,
      idempotency_key = v_key
  WHERE id = p_adjustment_id AND status = 'draft';

  IF v_note.bill_id IS NOT NULL AND v_note.adjustment_type = 'supplier_credit_note' THEN
    UPDATE public.supplier_bills
    SET outstanding_amount = outstanding_amount - v_note.total,
        status = CASE WHEN outstanding_amount - v_note.total = 0 THEN 'paid' ELSE 'partially_paid' END
    WHERE id = v_note.bill_id;
  ELSIF v_note.bill_id IS NOT NULL AND v_note.adjustment_type = 'supplier_debit_note' THEN
    UPDATE public.supplier_bills
    SET outstanding_amount = outstanding_amount + v_note.total,
        status = CASE WHEN status = 'paid' THEN 'partially_paid' ELSE status END
    WHERE id = v_note.bill_id;
  END IF;

  RETURN jsonb_build_object('outcome', 'posted', 'id', p_adjustment_id, 'journal_id', v_journal_id, 'status', 'posted');
END;
$$;

CREATE OR REPLACE FUNCTION public.create_supplier_payment(
  p_company_id uuid,
  p_supplier_id uuid,
  p_payment_date date,
  p_method text,
  p_amount numeric,
  p_currency text DEFAULT 'MYR',
  p_exchange_rate numeric DEFAULT 1,
  p_bank_account_id uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid;
BEGIN
  PERFORM public.require_permission(p_company_id, 'ap.payment.create');
  PERFORM public.ap_require_supplier(p_company_id, p_supplier_id);
  IF p_amount <= 0 THEN RAISE EXCEPTION 'payment amount must be greater than zero'; END IF;
  IF p_currency <> 'MYR' AND COALESCE(p_exchange_rate, 1) = 1 THEN
    RAISE EXCEPTION 'foreign currency payment requires an exchange rate';
  END IF;
  IF p_bank_account_id IS NOT NULL THEN
    PERFORM public.ap_require_account(p_company_id, p_bank_account_id);
  END IF;
  INSERT INTO public.supplier_payments (
    company_id, supplier_id, payment_date, method, amount, currency, exchange_rate, bank_account_id, created_by
  ) VALUES (
    p_company_id, p_supplier_id, p_payment_date, p_method, p_amount, p_currency, COALESCE(p_exchange_rate, 1), p_bank_account_id, auth.uid()
  ) RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.post_supplier_payment_result(p_payment_id uuid, p_idempotency_key text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_payment public.supplier_payments%ROWTYPE;
  v_existing public.supplier_payments%ROWTYPE;
  v_settings public.ap_settings%ROWTYPE;
  v_journal_id uuid;
  v_number text;
  v_bank uuid;
  v_functional numeric(20,4);
  v_key text;
BEGIN
  v_key := NULLIF(trim(COALESCE(p_idempotency_key, '')), '');
  SELECT * INTO v_payment FROM public.supplier_payments WHERE id = p_payment_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'supplier payment not found'; END IF;
  PERFORM public.require_permission(v_payment.company_id, 'ap.payment.post');
  IF v_key IS NOT NULL THEN
    PERFORM pg_advisory_xact_lock(hashtext(v_payment.company_id::text), hashtext('pay:' || v_key));
    SELECT * INTO v_existing FROM public.supplier_payments
    WHERE company_id = v_payment.company_id AND idempotency_key = v_key FOR UPDATE;
    IF FOUND THEN
      IF v_existing.id = p_payment_id AND v_existing.status = 'posted' THEN
        RETURN jsonb_build_object('outcome', 'replayed', 'id', v_existing.id, 'journal_id', v_existing.journal_id, 'status', 'posted');
      END IF;
      RETURN jsonb_build_object('outcome', 'conflict', 'id', v_existing.id, 'reason', 'supplier payment idempotency conflict');
    END IF;
  END IF;
  IF v_payment.status <> 'draft' OR v_payment.journal_id IS NOT NULL THEN
    RETURN jsonb_build_object('outcome', 'conflict', 'id', v_payment.id, 'reason', 'supplier payment is already posted');
  END IF;
  PERFORM public.ap_require_supplier(v_payment.company_id, v_payment.supplier_id);
  v_settings := public.ap_settings_for(v_payment.company_id);
  v_bank := COALESCE(
    v_payment.bank_account_id,
    CASE WHEN v_payment.method = 'cash' THEN COALESCE(v_settings.cash_account_id, v_settings.bank_account_id) ELSE v_settings.bank_account_id END
  );
  PERFORM public.ap_require_account(v_payment.company_id, v_bank);
  v_functional := round(v_payment.amount * v_payment.exchange_rate, 4);
  v_number := public.next_document_number(v_payment.company_id, 'supplier_payment', 'PAY-');
  INSERT INTO public.journal_entries (company_id, journal_date, description, source_type, source_id, status, created_by)
  VALUES (v_payment.company_id, v_payment.payment_date, 'Supplier payment ' || v_number, 'supplier_payment', v_payment.id, 'draft', auth.uid())
  RETURNING id INTO v_journal_id;
  PERFORM public.ar_insert_journal_line(v_payment.company_id, v_journal_id, 1, v_settings.advances_account_id, 'Supplier advances', v_functional, 0);
  PERFORM public.ar_insert_journal_line(v_payment.company_id, v_journal_id, 2, v_bank, 'Bank or cash', 0, v_functional);
  PERFORM public.post_journal_authorized(v_journal_id, 'ap.payment.post', 'supplier_payment');
  UPDATE public.supplier_payments
  SET status = 'posted', payment_number = v_number, journal_id = v_journal_id,
      functional_amount = v_functional, unallocated_amount = amount, idempotency_key = v_key
  WHERE id = p_payment_id AND status = 'draft';
  RETURN jsonb_build_object('outcome', 'posted', 'id', p_payment_id, 'journal_id', v_journal_id, 'status', 'posted');
END;
$$;

CREATE OR REPLACE FUNCTION public.allocate_supplier_payment_result(
  p_payment_id uuid,
  p_bill_id uuid,
  p_amount numeric,
  p_idempotency_key text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_payment public.supplier_payments%ROWTYPE;
  v_bill public.supplier_bills%ROWTYPE;
  v_settings public.ap_settings%ROWTYPE;
  v_id uuid;
  v_journal_id uuid;
  v_advance numeric(20,4);
  v_payable numeric(20,4);
  v_fx numeric(20,4);
  v_line integer := 1;
  v_key text;
  v_existing public.supplier_payment_allocations%ROWTYPE;
BEGIN
  v_key := NULLIF(trim(COALESCE(p_idempotency_key, '')), '');
  SELECT * INTO v_payment FROM public.supplier_payments WHERE id = p_payment_id FOR UPDATE;
  SELECT * INTO v_bill FROM public.supplier_bills WHERE id = p_bill_id FOR UPDATE;
  IF v_payment.id IS NULL OR v_bill.id IS NULL THEN
    RETURN jsonb_build_object('outcome', 'not_found', 'reason', 'payment or bill not found');
  END IF;
  PERFORM public.require_permission(v_payment.company_id, 'ap.payment.allocate');
  IF v_key IS NOT NULL THEN
    PERFORM pg_advisory_xact_lock(hashtext(v_payment.company_id::text), hashtext('alloc:' || v_key));
    SELECT * INTO v_existing FROM public.supplier_payment_allocations
    WHERE company_id = v_payment.company_id AND idempotency_key = v_key;
    IF FOUND THEN
      IF v_existing.payment_id = p_payment_id AND v_existing.bill_id = p_bill_id AND v_existing.amount = p_amount AND v_existing.status = 'posted' THEN
        RETURN jsonb_build_object('outcome', 'replayed', 'id', v_existing.id, 'status', 'posted');
      END IF;
      RETURN jsonb_build_object('outcome', 'conflict', 'id', v_existing.id, 'reason', 'allocation idempotency conflict');
    END IF;
  END IF;
  IF v_payment.status <> 'posted' OR v_bill.status NOT IN ('posted', 'partially_paid', 'overdue') THEN
    RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'payment and bill must be posted');
  END IF;
  IF v_payment.company_id <> v_bill.company_id OR v_payment.supplier_id <> v_bill.supplier_id OR v_payment.currency <> v_bill.currency THEN
    RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'payment and bill must share company, supplier, and currency');
  END IF;
  IF p_amount <= 0 OR p_amount > v_payment.unallocated_amount OR p_amount > v_bill.outstanding_amount THEN
    RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'allocation exceeds the payment or bill balance');
  END IF;

  v_settings := public.ap_settings_for(v_payment.company_id);
  v_advance := round(p_amount * v_payment.exchange_rate, 4);
  v_payable := round(p_amount * v_bill.exchange_rate, 4);
  v_fx := v_advance - v_payable;
  IF v_fx <> 0 AND (v_settings.fx_gain_account_id IS NULL OR v_settings.fx_loss_account_id IS NULL) THEN
    RAISE EXCEPTION 'foreign exchange account mapping is missing';
  END IF;

  INSERT INTO public.supplier_payment_allocations (company_id, payment_id, bill_id, amount, idempotency_key)
  VALUES (v_payment.company_id, p_payment_id, p_bill_id, p_amount, v_key)
  RETURNING id INTO v_id;

  INSERT INTO public.journal_entries (company_id, journal_date, description, source_type, source_id, status, created_by)
  VALUES (v_payment.company_id, v_payment.payment_date, 'Supplier payment allocation', 'supplier_payment_allocation', v_id, 'draft', auth.uid())
  RETURNING id INTO v_journal_id;
  v_line := public.ar_insert_journal_line(v_payment.company_id, v_journal_id, v_line, v_settings.payable_account_id, 'Accounts payable', v_payable, 0);
  v_line := public.ar_insert_journal_line(v_payment.company_id, v_journal_id, v_line, v_settings.advances_account_id, 'Supplier advances', 0, v_advance);
  IF v_fx > 0 THEN
    PERFORM public.ar_insert_journal_line(v_payment.company_id, v_journal_id, v_line, v_settings.fx_loss_account_id, 'Realised FX loss', v_fx, 0);
  ELSIF v_fx < 0 THEN
    PERFORM public.ar_insert_journal_line(v_payment.company_id, v_journal_id, v_line, v_settings.fx_gain_account_id, 'Realised FX gain', 0, -v_fx);
  END IF;
  PERFORM public.post_journal_authorized(v_journal_id, 'ap.payment.allocate', 'supplier_payment_allocation');

  UPDATE public.supplier_payment_allocations SET journal_id = v_journal_id WHERE id = v_id;
  UPDATE public.supplier_payments SET unallocated_amount = unallocated_amount - p_amount WHERE id = p_payment_id;
  UPDATE public.supplier_bills
  SET outstanding_amount = outstanding_amount - p_amount,
      status = CASE WHEN outstanding_amount - p_amount = 0 THEN 'paid' ELSE 'partially_paid' END
  WHERE id = p_bill_id;
  RETURN jsonb_build_object('outcome', 'posted', 'id', v_id, 'journal_id', v_journal_id, 'status', 'posted');
END;
$$;

CREATE OR REPLACE FUNCTION public.unallocate_supplier_payment(p_allocation_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_alloc public.supplier_payment_allocations%ROWTYPE;
BEGIN
  SELECT * INTO v_alloc FROM public.supplier_payment_allocations WHERE id = p_allocation_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'allocation not found'; END IF;
  PERFORM public.require_permission(v_alloc.company_id, 'ap.payment.allocate');
  IF v_alloc.status <> 'posted' THEN RAISE EXCEPTION 'allocation is already reversed'; END IF;
  PERFORM 1 FROM public.supplier_payments WHERE id = v_alloc.payment_id FOR UPDATE;
  IF v_alloc.bill_id IS NOT NULL THEN
    PERFORM 1 FROM public.supplier_bills WHERE id = v_alloc.bill_id FOR UPDATE;
  END IF;
  PERFORM public.reverse_journal(v_alloc.journal_id, CURRENT_DATE, 'supplier payment unallocation');
  UPDATE public.supplier_payment_allocations SET status = 'unallocated' WHERE id = p_allocation_id;
  UPDATE public.supplier_payments SET unallocated_amount = unallocated_amount + v_alloc.amount WHERE id = v_alloc.payment_id;
  IF v_alloc.bill_id IS NOT NULL THEN
    UPDATE public.supplier_bills
    SET outstanding_amount = outstanding_amount + v_alloc.amount,
        status = 'partially_paid'
    WHERE id = v_alloc.bill_id;
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.reverse_supplier_payment(p_payment_id uuid, p_reason text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_payment public.supplier_payments%ROWTYPE;
  v_alloc record;
BEGIN
  SELECT * INTO v_payment FROM public.supplier_payments WHERE id = p_payment_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'supplier payment not found'; END IF;
  PERFORM public.require_permission(v_payment.company_id, 'ap.payment.reverse');
  IF v_payment.status <> 'posted' THEN RAISE EXCEPTION 'only a posted payment can be reversed'; END IF;
  IF p_reason IS NULL OR length(trim(p_reason)) = 0 THEN RAISE EXCEPTION 'payment reversal reason is required'; END IF;
  FOR v_alloc IN SELECT id FROM public.supplier_payment_allocations WHERE payment_id = p_payment_id AND status = 'posted' LOOP
    PERFORM public.unallocate_supplier_payment(v_alloc.id);
  END LOOP;
  PERFORM public.reverse_journal(v_payment.journal_id, CURRENT_DATE, trim(p_reason));
  UPDATE public.supplier_payments SET status = 'reversed', unallocated_amount = 0 WHERE id = p_payment_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.import_supplier_opening_balances(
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
  PERFORM public.require_permission(p_company_id, 'ap.opening_balance.create');
  SELECT * INTO v_year FROM public.fiscal_years WHERE id = p_fiscal_year_id AND company_id = p_company_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'fiscal year not found'; END IF;
  IF p_opening_date <> v_year.starts_on THEN
    RAISE EXCEPTION 'supplier opening balances must be dated on the first day of the fiscal year';
  END IF;
  IF EXISTS (SELECT 1 FROM public.supplier_opening_batches WHERE company_id = p_company_id AND fiscal_year_id = p_fiscal_year_id) THEN
    RAISE EXCEPTION 'supplier opening balances are already imported for this fiscal year';
  END IF;
  INSERT INTO public.supplier_opening_batches (company_id, fiscal_year_id, opening_date, source_reference)
  VALUES (p_company_id, p_fiscal_year_id, p_opening_date, p_source_reference)
  RETURNING id INTO v_id;
  FOR v_item IN SELECT value FROM jsonb_array_elements(p_items) LOOP
    PERFORM public.ap_supplier_in_company(p_company_id, (v_item ->> 'supplier_id')::uuid);
    INSERT INTO public.supplier_opening_items (
      company_id, batch_id, supplier_id, document_reference, document_date, due_date, currency, exchange_rate, amount
    ) VALUES (
      p_company_id, v_id, (v_item ->> 'supplier_id')::uuid, v_item ->> 'document_reference',
      COALESCE((v_item ->> 'document_date')::date, p_opening_date),
      COALESCE((v_item ->> 'due_date')::date, p_opening_date),
      COALESCE(v_item ->> 'currency', 'MYR'),
      COALESCE((v_item ->> 'exchange_rate')::numeric, 1),
      (v_item ->> 'amount')::numeric
    );
  END LOOP;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.post_supplier_opening_balances_result(p_batch_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_batch public.supplier_opening_batches%ROWTYPE;
  v_settings public.ap_settings%ROWTYPE;
  v_total numeric(20,4);
  v_control numeric(20,4);
  v_journal_id uuid;
  v_item record;
  v_bill_id uuid;
  v_currency text;
BEGIN
  SELECT * INTO v_batch FROM public.supplier_opening_batches WHERE id = p_batch_id FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('outcome', 'not_found', 'reason', 'opening batch not found');
  END IF;
  PERFORM public.require_permission(v_batch.company_id, 'ap.opening_balance.post');
  IF v_batch.status = 'posted' THEN
    RETURN jsonb_build_object('outcome', 'conflict', 'reason', 'supplier opening balances are already posted');
  END IF;
  SELECT COALESCE(sum(round(amount * exchange_rate, 4)), 0) INTO v_total
  FROM public.supplier_opening_items WHERE batch_id = p_batch_id;
  IF v_total <= 0 THEN
    RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'supplier opening balance must be greater than zero');
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.supplier_opening_items
    WHERE batch_id = p_batch_id
    GROUP BY supplier_id, COALESCE(document_reference, '')
    HAVING count(*) > 1
  ) THEN
    RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'duplicate supplier opening documents');
  END IF;

  v_settings := public.ap_settings_for(v_batch.company_id);
  SELECT base_currency INTO v_currency FROM public.companies WHERE id = v_batch.company_id;
  IF v_currency <> 'MYR' OR v_settings.functional_currency <> 'MYR' THEN
    RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'supplier opening balances require MYR functional currency');
  END IF;
  PERFORM public.ap_require_account(v_batch.company_id, v_settings.payable_account_id);

  SELECT COALESCE(sum(jl.credit - jl.debit), 0) INTO v_control
  FROM public.journal_lines jl
  JOIN public.journal_entries je ON je.id = jl.journal_id
  WHERE je.company_id = v_batch.company_id
    AND jl.account_id = v_settings.payable_account_id
    AND je.status IN ('posted', 'reversed')
    AND je.journal_date <= v_batch.opening_date;

  IF v_control = 0 THEN
    INSERT INTO public.journal_entries (company_id, journal_date, description, source_type, source_id, status, created_by)
    VALUES (v_batch.company_id, v_batch.opening_date, 'Supplier opening balances', 'ap_opening_balance', v_batch.id, 'draft', auth.uid())
    RETURNING id INTO v_journal_id;
    PERFORM public.ar_insert_journal_line(v_batch.company_id, v_journal_id, 1, v_settings.opening_equity_account_id, 'Opening equity', v_total, 0);
    PERFORM public.ar_insert_journal_line(v_batch.company_id, v_journal_id, 2, v_settings.payable_account_id, 'Accounts payable', 0, v_total);
    PERFORM public.post_journal_authorized(v_journal_id, 'ap.opening_balance.post', 'ap_opening_balance');
  ELSIF v_control <> v_total THEN
    RETURN jsonb_build_object(
      'outcome', 'rejected',
      'reason', 'supplier opening balances do not match the AP control account',
      'control_balance', v_control,
      'opening_total', v_total,
      'payable_account_id', v_settings.payable_account_id
    );
  ELSE
    SELECT je.id INTO v_journal_id
    FROM public.journal_entries je
    JOIN public.journal_lines jl ON jl.journal_id = je.id
    WHERE je.company_id = v_batch.company_id
      AND jl.account_id = v_settings.payable_account_id
      AND je.status = 'posted'
      AND je.journal_date <= v_batch.opening_date
    ORDER BY je.posted_at
    LIMIT 1;
  END IF;

  FOR v_item IN SELECT * FROM public.supplier_opening_items WHERE batch_id = p_batch_id LOOP
    INSERT INTO public.supplier_bills (
      company_id, supplier_id, bill_number, supplier_invoice_number, supplier_invoice_date, received_date, due_date,
      currency, exchange_rate, subtotal, tax_total, total, functional_total, outstanding_amount,
      status, is_opening, journal_id, posted_by, posted_at, created_by, duplicate_override
    ) VALUES (
      v_item.company_id, v_item.supplier_id,
      COALESCE(v_item.document_reference, public.next_document_number(v_item.company_id, 'ap_opening_bill', 'OPB-')),
      COALESCE(v_item.document_reference, 'OPENING'),
      COALESCE(v_item.document_date, v_batch.opening_date),
      v_batch.opening_date,
      COALESCE(v_item.due_date, v_batch.opening_date),
      v_item.currency, v_item.exchange_rate, v_item.amount, 0, v_item.amount,
      round(v_item.amount * v_item.exchange_rate, 4), v_item.amount,
      'posted', true, v_journal_id, auth.uid(), now(), auth.uid(), true
    ) RETURNING id INTO v_bill_id;
    UPDATE public.supplier_opening_items SET bill_id = v_bill_id WHERE id = v_item.id;
  END LOOP;

  UPDATE public.supplier_opening_batches SET status = 'posted', journal_id = v_journal_id WHERE id = p_batch_id;
  RETURN jsonb_build_object(
    'outcome', CASE WHEN v_control = 0 THEN 'posted' ELSE 'linked' END,
    'journal_id', v_journal_id,
    'control_balance', v_control,
    'opening_total', v_total
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.supplier_statement(p_company_id uuid, p_supplier_id uuid, p_from date, p_to date)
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
  PERFORM public.require_permission(p_company_id, 'ap.report.read');
  PERFORM public.ap_supplier_in_company(p_company_id, p_supplier_id);
  SELECT
    COALESCE((SELECT sum(total) FROM public.supplier_bills WHERE company_id = p_company_id AND supplier_id = p_supplier_id AND status IN ('posted', 'partially_paid', 'paid', 'overdue') AND supplier_invoice_date < p_from), 0)
    + COALESCE((SELECT sum(total) FROM public.supplier_adjustments WHERE company_id = p_company_id AND supplier_id = p_supplier_id AND adjustment_type = 'supplier_debit_note' AND status = 'posted' AND adjustment_date < p_from), 0)
    - COALESCE((SELECT sum(total) FROM public.supplier_adjustments WHERE company_id = p_company_id AND supplier_id = p_supplier_id AND adjustment_type = 'supplier_credit_note' AND status = 'posted' AND adjustment_date < p_from), 0)
    - COALESCE((SELECT sum(amount) FROM public.supplier_payments WHERE company_id = p_company_id AND supplier_id = p_supplier_id AND status = 'posted' AND payment_date < p_from), 0)
  INTO v_opening;

  RETURN QUERY
  WITH movements AS (
    SELECT b.supplier_invoice_date AS entry_date, 'bill'::text AS document_type, COALESCE(b.bill_number, b.supplier_invoice_number) AS document_number, b.total AS credit, 0::numeric AS debit
    FROM public.supplier_bills b
    WHERE b.company_id = p_company_id AND b.supplier_id = p_supplier_id
      AND b.status IN ('posted', 'partially_paid', 'paid', 'overdue')
      AND b.supplier_invoice_date BETWEEN p_from AND p_to
    UNION ALL
    SELECT a.adjustment_date, a.adjustment_type, COALESCE(a.adjustment_number, a.id::text),
      CASE WHEN a.adjustment_type = 'supplier_debit_note' THEN a.total ELSE 0 END,
      CASE WHEN a.adjustment_type = 'supplier_credit_note' THEN a.total ELSE 0 END
    FROM public.supplier_adjustments a
    WHERE a.company_id = p_company_id AND a.supplier_id = p_supplier_id AND a.status = 'posted'
      AND a.adjustment_date BETWEEN p_from AND p_to
    UNION ALL
    SELECT p.payment_date, 'payment', COALESCE(p.payment_number, p.id::text), 0, p.amount
    FROM public.supplier_payments p
    WHERE p.company_id = p_company_id AND p.supplier_id = p_supplier_id AND p.status = 'posted'
      AND p.payment_date BETWEEN p_from AND p_to
  )
  SELECT m.entry_date, m.document_type, m.document_number, m.debit, m.credit,
         v_opening + sum(m.credit - m.debit) OVER (ORDER BY m.entry_date, m.document_number)
  FROM movements m
  ORDER BY m.entry_date, m.document_number;
END;
$$;

CREATE OR REPLACE FUNCTION public.ap_aging(p_company_id uuid, p_as_of date)
RETURNS TABLE (
  supplier_id uuid,
  supplier_code text,
  current_amount numeric,
  days_1_30 numeric,
  days_31_60 numeric,
  days_61_90 numeric,
  days_over_90 numeric,
  total_outstanding numeric,
  functional_outstanding numeric,
  unallocated_advances numeric
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  PERFORM public.require_permission(p_company_id, 'ap.report.read');
  RETURN QUERY
  WITH open_items AS (
    SELECT b.supplier_id, b.due_date, b.outstanding_amount, round(b.outstanding_amount * b.exchange_rate, 4) AS functional_amount
    FROM public.supplier_bills b
    WHERE b.company_id = p_company_id
      AND b.status IN ('posted', 'partially_paid', 'overdue')
      AND b.supplier_invoice_date <= p_as_of
      AND b.outstanding_amount > 0
    UNION ALL
    SELECT a.supplier_id, a.adjustment_date, a.outstanding_amount, round(a.outstanding_amount * a.exchange_rate, 4)
    FROM public.supplier_adjustments a
    WHERE a.company_id = p_company_id
      AND a.adjustment_type = 'supplier_debit_note'
      AND a.status = 'posted'
      AND a.bill_id IS NULL
      AND a.adjustment_date <= p_as_of
      AND a.outstanding_amount > 0
  )
  SELECT s.id, s.supplier_code,
    COALESCE(sum(CASE WHEN p_as_of <= i.due_date THEN i.outstanding_amount ELSE 0 END), 0),
    COALESCE(sum(CASE WHEN p_as_of - i.due_date BETWEEN 1 AND 30 THEN i.outstanding_amount ELSE 0 END), 0),
    COALESCE(sum(CASE WHEN p_as_of - i.due_date BETWEEN 31 AND 60 THEN i.outstanding_amount ELSE 0 END), 0),
    COALESCE(sum(CASE WHEN p_as_of - i.due_date BETWEEN 61 AND 90 THEN i.outstanding_amount ELSE 0 END), 0),
    COALESCE(sum(CASE WHEN p_as_of - i.due_date > 90 THEN i.outstanding_amount ELSE 0 END), 0),
    COALESCE(sum(i.outstanding_amount), 0),
    COALESCE(sum(i.functional_amount), 0),
    COALESCE((
      SELECT sum(p.unallocated_amount) FROM public.supplier_payments p
      WHERE p.company_id = p_company_id AND p.supplier_id = s.id AND p.status = 'posted' AND p.payment_date <= p_as_of
    ), 0)
  FROM public.suppliers s
  LEFT JOIN open_items i ON i.supplier_id = s.id
  WHERE s.company_id = p_company_id
  GROUP BY s.id, s.supplier_code;
END;
$$;

CREATE OR REPLACE FUNCTION public.ap_control_balance(p_company_id uuid, p_as_of date)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_settings public.ap_settings%ROWTYPE;
  v_balance numeric(20,4);
BEGIN
  PERFORM public.require_permission(p_company_id, 'ap.report.read');
  v_settings := public.ap_settings_for(p_company_id);
  SELECT COALESCE(sum(jl.credit - jl.debit), 0) INTO v_balance
  FROM public.journal_lines jl
  JOIN public.journal_entries je ON je.id = jl.journal_id
  WHERE je.company_id = p_company_id
    AND jl.account_id = v_settings.payable_account_id
    AND je.status IN ('posted', 'reversed')
    AND je.journal_date <= p_as_of;
  RETURN v_balance;
END;
$$;

REVOKE ALL ON FUNCTION public.ap_supplier_in_company(uuid, uuid) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ap_require_supplier(uuid, uuid) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ap_settings_for(uuid) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ap_require_account(uuid, uuid) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ap_requires_approval(uuid, text, numeric) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ap_credit_exposure(uuid) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.assert_supplier_credit(uuid, uuid, numeric) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.recalculate_supplier_bill(uuid) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.refresh_purchase_order_status(uuid) FROM PUBLIC, authenticated, anon;

GRANT EXECUTE ON FUNCTION public.configure_ap_settings(uuid, uuid, uuid, uuid, uuid, uuid, uuid, uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_ap_approval_threshold(uuid, text, numeric) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_supplier(uuid, text, text, text, text, text, text, integer, numeric, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_supplier(uuid, text, text, text, numeric, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_supplier_status(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.upsert_supplier_bank_account(uuid, text, text, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_purchase_requisition(uuid, date, jsonb, text, date, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.submit_purchase_requisition(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.approve_purchase_requisition(uuid, boolean, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_purchase_order(uuid, uuid, date, jsonb, text, numeric, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.approve_purchase_order(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.send_purchase_order(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_goods_received_note(uuid, date, jsonb, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.post_goods_received_note_result(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reverse_goods_received_note(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_supplier_bill(uuid, uuid, text, date, date, date, jsonb, text, numeric, text, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.approve_supplier_bill_duplicate(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.post_supplier_bill_result(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_supplier_adjustment(uuid, uuid, text, date, jsonb, uuid, text, numeric) TO authenticated;
GRANT EXECUTE ON FUNCTION public.post_supplier_adjustment_result(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_supplier_payment(uuid, uuid, date, text, numeric, text, numeric, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.post_supplier_payment_result(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.allocate_supplier_payment_result(uuid, uuid, numeric, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.unallocate_supplier_payment(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reverse_supplier_payment(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.import_supplier_opening_balances(uuid, uuid, date, text, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.post_supplier_opening_balances_result(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.supplier_statement(uuid, uuid, date, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ap_aging(uuid, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ap_control_balance(uuid, date) TO authenticated;

INSERT INTO public.schema_migrations (version)
VALUES ('202612230016_phase3_ap_functions')
ON CONFLICT (version) DO NOTHING;
