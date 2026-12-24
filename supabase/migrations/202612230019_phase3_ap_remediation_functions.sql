-- Phase 3 AP remediation functions.
-- Replaces posting, conversion, credit, reversal, and aging behaviour.
-- Migrations 202612230001 through 202612230017 are not modified.

DROP FUNCTION IF EXISTS public.create_supplier_adjustment(uuid, uuid, text, date, jsonb, uuid, text, numeric);
DROP FUNCTION IF EXISTS public.post_supplier_bill_result(uuid, text);
DROP FUNCTION IF EXISTS public.create_purchase_order(uuid, uuid, date, jsonb, text, numeric, uuid);
DROP FUNCTION IF EXISTS public.assert_supplier_credit(uuid, uuid, numeric);
DROP FUNCTION IF EXISTS public.ap_aging(uuid, date);

CREATE OR REPLACE FUNCTION public.ap_adjustment_amounts(
  p_amount numeric,
  p_tax_rate numeric,
  p_price_mode text,
  OUT line_net numeric,
  OUT tax_amount numeric,
  OUT line_gross numeric
)
LANGUAGE plpgsql
IMMUTABLE
SET search_path = public, pg_temp
AS $$
BEGIN
  IF p_amount IS NULL OR p_amount <= 0 OR p_tax_rate IS NULL OR p_tax_rate < 0 THEN
    RAISE EXCEPTION 'adjustment amount or tax rate is invalid';
  END IF;
  IF p_price_mode = 'inclusive' THEN
    line_gross := round(p_amount, 4);
    IF p_tax_rate = 0 THEN
      line_net := line_gross;
      tax_amount := 0;
    ELSE
      line_net := round(line_gross / (1 + p_tax_rate), 4);
      tax_amount := line_gross - line_net;
    END IF;
  ELSIF p_price_mode = 'exclusive' THEN
    line_net := round(p_amount, 4);
    tax_amount := round(line_net * p_tax_rate, 4);
    line_gross := line_net + tax_amount;
  ELSE
    RAISE EXCEPTION 'price mode must be exclusive or inclusive';
  END IF;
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
  v_credits numeric(20,4);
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

  -- Unallocated advances reduce exposure. They do not settle a bill.
  SELECT COALESCE(sum(round(unallocated_amount * exchange_rate, 4)), 0) INTO v_advances
  FROM public.supplier_payments
  WHERE supplier_id = p_supplier_id AND status = 'posted' AND unallocated_amount > 0;

  -- Unallocated supplier credits reduce exposure. They are not treated as allocated.
  SELECT COALESCE(sum(round(outstanding_amount * exchange_rate, 4)), 0) INTO v_credits
  FROM public.supplier_adjustments
  WHERE supplier_id = p_supplier_id
    AND adjustment_type = 'supplier_credit_note'
    AND status = 'posted'
    AND outstanding_amount > 0;

  RETURN v_bills + v_debits - v_advances - v_credits;
END;
$$;

CREATE OR REPLACE FUNCTION public.assert_supplier_credit(
  p_company_id uuid,
  p_supplier_id uuid,
  p_additional numeric,
  p_override boolean DEFAULT false,
  p_reason text DEFAULT NULL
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
  FROM public.supplier_credit_limits
  WHERE supplier_id = p_supplier_id AND company_id = p_company_id
  FOR UPDATE;

  IF v_limit IS NULL THEN
    RETURN;
  END IF;

  v_exposure := public.ap_credit_exposure(p_supplier_id);
  IF v_exposure + COALESCE(p_additional, 0) <= v_limit THEN
    RETURN;
  END IF;

  IF NOT COALESCE(p_override, false) THEN
    RAISE EXCEPTION 'supplier bill exceeds the supplier credit limit';
  END IF;
  IF NOT public.has_permission(p_company_id, 'ap.credit.override') THEN
    RAISE EXCEPTION 'permission denied: ap.credit.override';
  END IF;
  IF p_reason IS NULL OR length(trim(p_reason)) = 0 THEN
    RAISE EXCEPTION 'credit override reason is required';
  END IF;

  PERFORM public.write_audit(
    p_company_id, 'ap.credit.override', 'supplier', p_supplier_id::text, NULL,
    jsonb_build_object(
      'credit_limit', v_limit,
      'exposure', v_exposure,
      'additional', p_additional,
      'reason', trim(p_reason)
    )
  );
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
  p_exchange_rate numeric DEFAULT 1,
  p_price_mode text DEFAULT 'exclusive'
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid;
  v_item jsonb;
  v_bill public.supplier_bills%ROWTYPE;
  v_rate numeric(9,6);
  v_net numeric(20,4);
  v_tax numeric(20,4);
  v_gross numeric(20,4);
  v_supplied_tax numeric(20,4);
  v_subtotal numeric(20,4) := 0;
  v_tax_total numeric(20,4) := 0;
  v_total numeric(20,4) := 0;
BEGIN
  PERFORM public.require_permission(p_company_id, 'ap.adjustment.create');
  PERFORM public.ap_require_supplier(p_company_id, p_supplier_id);
  IF p_adjustment_type NOT IN ('supplier_credit_note', 'supplier_debit_note') THEN
    RAISE EXCEPTION 'adjustment type is invalid';
  END IF;
  IF p_price_mode NOT IN ('exclusive', 'inclusive') THEN
    RAISE EXCEPTION 'price mode must be exclusive or inclusive';
  END IF;
  IF p_currency <> 'MYR' AND COALESCE(p_exchange_rate, 1) = 1 THEN
    RAISE EXCEPTION 'foreign currency adjustment requires an exchange rate';
  END IF;
  IF jsonb_typeof(p_lines) <> 'array' OR jsonb_array_length(p_lines) < 1 THEN
    RAISE EXCEPTION 'adjustment requires at least one line';
  END IF;
  IF p_bill_id IS NOT NULL THEN
    SELECT * INTO v_bill FROM public.supplier_bills WHERE id = p_bill_id;
    IF NOT FOUND OR v_bill.company_id <> p_company_id OR v_bill.supplier_id <> p_supplier_id THEN
      RAISE EXCEPTION 'adjustment and bill must belong to the same supplier and company';
    END IF;
  END IF;

  INSERT INTO public.supplier_adjustments (
    company_id, supplier_id, bill_id, adjustment_type, adjustment_date, currency, exchange_rate, price_mode, created_by
  ) VALUES (
    p_company_id, p_supplier_id, p_bill_id, p_adjustment_type, p_adjustment_date, p_currency,
    COALESCE(p_exchange_rate, 1), p_price_mode, auth.uid()
  ) RETURNING id INTO v_id;

  FOR v_item IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
    PERFORM public.ap_require_account(p_company_id, (v_item ->> 'expense_account_id')::uuid);
    v_rate := public.ar_tax_rate(p_company_id, NULLIF(v_item ->> 'tax_code_id', '')::uuid);
    SELECT a.line_net, a.tax_amount, a.line_gross
      INTO v_net, v_tax, v_gross
    FROM public.ap_adjustment_amounts((v_item ->> 'amount')::numeric, v_rate, p_price_mode) a;
    IF v_item ? 'tax_amount' AND NULLIF(v_item ->> 'tax_amount', '') IS NOT NULL THEN
      v_supplied_tax := round((v_item ->> 'tax_amount')::numeric, 4);
      IF v_supplied_tax <> v_tax THEN
        RAISE EXCEPTION 'supplied tax amount does not match the configured tax calculation';
      END IF;
    END IF;
    INSERT INTO public.supplier_adjustment_lines (
      company_id, adjustment_id, description, amount, tax_amount, expense_account_id, tax_code_id, line_net, line_gross
    ) VALUES (
      p_company_id, v_id, v_item ->> 'description', (v_item ->> 'amount')::numeric, v_tax,
      (v_item ->> 'expense_account_id')::uuid, NULLIF(v_item ->> 'tax_code_id', '')::uuid, v_net, v_gross
    );
    v_subtotal := v_subtotal + v_net;
    v_tax_total := v_tax_total + v_tax;
    v_total := v_total + v_gross;
  END LOOP;

  IF v_total <> v_subtotal + v_tax_total THEN
    RAISE EXCEPTION 'adjustment gross payable does not equal net plus tax';
  END IF;

  UPDATE public.supplier_adjustments
  SET subtotal = v_subtotal, tax_total = v_tax_total, total = v_total
  WHERE id = v_id;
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
  v_expense numeric(20,4) := 0;
  v_tax_functional numeric(20,4);
  v_source text;
  v_permission text := 'ap.adjustment.post';
  v_key text;
  v_alloc_id uuid;
BEGIN
  v_key := NULLIF(trim(COALESCE(p_idempotency_key, '')), '');
  SELECT * INTO v_note FROM public.supplier_adjustments WHERE id = p_adjustment_id FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('outcome', 'not_found', 'reason', 'supplier adjustment not found');
  END IF;
  PERFORM public.require_permission(v_note.company_id, v_permission);
  IF v_key IS NOT NULL THEN
    PERFORM pg_advisory_xact_lock(hashtext(v_note.company_id::text), hashtext('adj:' || v_key));
    IF EXISTS (
      SELECT 1 FROM public.supplier_adjustments
      WHERE company_id = v_note.company_id AND idempotency_key = v_key AND id <> p_adjustment_id
    ) THEN
      RETURN jsonb_build_object('outcome', 'conflict', 'id', p_adjustment_id, 'reason', 'supplier adjustment idempotency conflict');
    END IF;
    IF v_note.status = 'posted' AND v_note.idempotency_key IS NOT DISTINCT FROM v_key THEN
      RETURN jsonb_build_object('outcome', 'replayed', 'id', v_note.id, 'journal_id', v_note.journal_id, 'status', 'posted');
    END IF;
  END IF;
  IF v_note.status = 'posted' THEN
    RETURN jsonb_build_object('outcome', 'replayed', 'id', v_note.id, 'journal_id', v_note.journal_id, 'status', 'posted');
  END IF;
  IF v_note.status <> 'draft' THEN
    RETURN jsonb_build_object('outcome', 'conflict', 'id', v_note.id, 'reason', 'supplier adjustment is already posted');
  END IF;
  IF v_note.total <> v_note.subtotal + v_note.tax_total OR v_note.total <= 0 THEN
    RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'adjustment totals are inconsistent');
  END IF;

  IF v_note.bill_id IS NOT NULL THEN
    SELECT * INTO v_bill FROM public.supplier_bills WHERE id = v_note.bill_id FOR UPDATE;
    IF v_bill.company_id <> v_note.company_id OR v_bill.supplier_id <> v_note.supplier_id THEN
      RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'adjustment and bill must belong to the same supplier and company');
    END IF;
    IF v_bill.status NOT IN ('posted', 'partially_paid', 'overdue') THEN
      RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'linked bill must be posted');
    END IF;
    IF v_bill.currency <> v_note.currency THEN
      RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'adjustment and bill must share a currency');
    END IF;
    IF v_note.adjustment_type = 'supplier_credit_note' AND v_note.total > v_bill.outstanding_amount THEN
      RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'credit note exceeds the remaining bill balance');
    END IF;
  END IF;

  v_settings := public.ap_settings_for(v_note.company_id);
  IF v_note.tax_total > 0 AND v_settings.input_tax_account_id IS NULL THEN
    RAISE EXCEPTION 'input tax account mapping is missing';
  END IF;
  v_functional := round(v_note.total * v_note.exchange_rate, 4);
  v_source := CASE WHEN v_note.adjustment_type = 'supplier_credit_note' THEN 'supplier_credit_note' ELSE 'supplier_debit_note' END;
  v_number := public.next_document_number(
    v_note.company_id, v_source,
    CASE WHEN v_note.adjustment_type = 'supplier_credit_note' THEN 'SCN-' ELSE 'SDN-' END
  );
  INSERT INTO public.journal_entries (company_id, journal_date, description, source_type, source_id, status, created_by)
  VALUES (v_note.company_id, v_note.adjustment_date, 'Supplier adjustment ' || v_number, v_source, v_note.id, 'draft', auth.uid())
  RETURNING id INTO v_journal_id;

  IF v_note.adjustment_type = 'supplier_credit_note' THEN
    v_line := public.ar_insert_journal_line(
      v_note.company_id, v_journal_id, v_line, v_settings.payable_account_id, 'Accounts payable', v_functional, 0
    );
    FOR v_item IN SELECT * FROM public.supplier_adjustment_lines WHERE adjustment_id = p_adjustment_id ORDER BY id LOOP
      v_expense := v_expense + round(v_item.line_net * v_note.exchange_rate, 4);
      v_line := public.ar_insert_journal_line(
        v_note.company_id, v_journal_id, v_line, v_item.expense_account_id, 'Supplier credit note',
        0, round(v_item.line_net * v_note.exchange_rate, 4)
      );
    END LOOP;
    v_tax_functional := v_functional - v_expense;
    IF v_tax_functional < 0 THEN
      RAISE EXCEPTION 'credit note journal components exceed the gross payable';
    END IF;
    IF v_tax_functional > 0 THEN
      PERFORM public.ar_insert_journal_line(
        v_note.company_id, v_journal_id, v_line, v_settings.input_tax_account_id, 'Input tax reversal', 0, v_tax_functional
      );
    END IF;
  ELSE
    FOR v_item IN SELECT * FROM public.supplier_adjustment_lines WHERE adjustment_id = p_adjustment_id ORDER BY id LOOP
      v_expense := v_expense + round(v_item.line_net * v_note.exchange_rate, 4);
      v_line := public.ar_insert_journal_line(
        v_note.company_id, v_journal_id, v_line, v_item.expense_account_id, 'Supplier debit note',
        round(v_item.line_net * v_note.exchange_rate, 4), 0
      );
    END LOOP;
    v_tax_functional := v_functional - v_expense;
    IF v_tax_functional < 0 THEN
      RAISE EXCEPTION 'debit note journal components exceed the gross payable';
    END IF;
    IF v_tax_functional > 0 THEN
      v_line := public.ar_insert_journal_line(
        v_note.company_id, v_journal_id, v_line, v_settings.input_tax_account_id, 'Recoverable input tax', v_tax_functional, 0
      );
    END IF;
    PERFORM public.ar_insert_journal_line(
      v_note.company_id, v_journal_id, v_line, v_settings.payable_account_id, 'Accounts payable', 0, v_functional
    );
    PERFORM public.assert_supplier_credit(v_note.company_id, v_note.supplier_id, v_functional);
  END IF;

  PERFORM public.post_journal_authorized(v_journal_id, v_permission, v_source);
  UPDATE public.supplier_adjustments
  SET status = 'posted',
      adjustment_number = v_number,
      journal_id = v_journal_id,
      outstanding_amount = CASE
        WHEN adjustment_type = 'supplier_debit_note' AND bill_id IS NULL THEN total
        WHEN adjustment_type = 'supplier_credit_note' AND bill_id IS NULL THEN total
        ELSE 0
      END,
      idempotency_key = v_key
  WHERE id = p_adjustment_id AND status = 'draft';

  IF v_note.bill_id IS NOT NULL AND v_note.adjustment_type = 'supplier_credit_note' THEN
    INSERT INTO public.supplier_credit_allocations (
      company_id, credit_note_id, bill_id, amount, allocated_on, idempotency_key
    ) VALUES (
      v_note.company_id, v_note.id, v_note.bill_id, v_note.total, v_note.adjustment_date,
      CASE WHEN v_key IS NULL THEN NULL ELSE 'linked:' || v_key END
    ) RETURNING id INTO v_alloc_id;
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

  PERFORM public.write_audit(
    v_note.company_id, 'supplier_adjustment.posted', 'supplier_adjustment', p_adjustment_id::text, NULL,
    jsonb_build_object('journal_id', v_journal_id, 'gross', v_note.total, 'tax', v_note.tax_total)
  );
  RETURN jsonb_build_object('outcome', 'posted', 'id', p_adjustment_id, 'journal_id', v_journal_id, 'status', 'posted');
END;
$$;

CREATE OR REPLACE FUNCTION public.allocate_supplier_credit_result(
  p_credit_note_id uuid,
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
  v_note public.supplier_adjustments%ROWTYPE;
  v_bill public.supplier_bills%ROWTYPE;
  v_existing public.supplier_credit_allocations%ROWTYPE;
  v_id uuid;
  v_key text;
BEGIN
  v_key := NULLIF(trim(COALESCE(p_idempotency_key, '')), '');
  SELECT * INTO v_note FROM public.supplier_adjustments WHERE id = p_credit_note_id FOR UPDATE;
  SELECT * INTO v_bill FROM public.supplier_bills WHERE id = p_bill_id FOR UPDATE;
  IF v_note.id IS NULL OR v_bill.id IS NULL THEN
    RETURN jsonb_build_object('outcome', 'not_found', 'reason', 'credit note or bill not found');
  END IF;
  PERFORM public.require_permission(v_note.company_id, 'ap.payment.allocate');
  IF v_key IS NOT NULL THEN
    PERFORM pg_advisory_xact_lock(hashtext(v_note.company_id::text), hashtext('credit-alloc:' || v_key));
    SELECT * INTO v_existing FROM public.supplier_credit_allocations
    WHERE company_id = v_note.company_id AND idempotency_key = v_key;
    IF FOUND THEN
      IF v_existing.credit_note_id = p_credit_note_id AND v_existing.bill_id = p_bill_id AND v_existing.amount = p_amount AND v_existing.status = 'posted' THEN
        RETURN jsonb_build_object('outcome', 'replayed', 'id', v_existing.id, 'status', 'posted');
      END IF;
      RETURN jsonb_build_object('outcome', 'conflict', 'reason', 'credit allocation idempotency conflict');
    END IF;
  END IF;
  IF v_note.adjustment_type <> 'supplier_credit_note' OR v_note.status <> 'posted' OR v_note.bill_id IS NOT NULL THEN
    RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'only a posted standalone credit note can be allocated');
  END IF;
  IF v_bill.status NOT IN ('posted', 'partially_paid', 'overdue') THEN
    RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'bill must be posted');
  END IF;
  IF v_note.company_id <> v_bill.company_id OR v_note.supplier_id <> v_bill.supplier_id OR v_note.currency <> v_bill.currency THEN
    RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'credit note and bill must share company, supplier, and currency');
  END IF;
  IF p_amount <= 0 OR p_amount > v_note.outstanding_amount OR p_amount > v_bill.outstanding_amount THEN
    RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'allocation exceeds the credit or bill balance');
  END IF;

  -- The credit note journal already reduced accounts payable. Allocation is subledger only.
  INSERT INTO public.supplier_credit_allocations (
    company_id, credit_note_id, bill_id, amount, allocated_on, idempotency_key
  ) VALUES (
    v_note.company_id, p_credit_note_id, p_bill_id, p_amount, CURRENT_DATE, v_key
  ) RETURNING id INTO v_id;
  UPDATE public.supplier_adjustments SET outstanding_amount = outstanding_amount - p_amount WHERE id = p_credit_note_id;
  UPDATE public.supplier_bills
  SET outstanding_amount = outstanding_amount - p_amount,
      status = CASE WHEN outstanding_amount - p_amount = 0 THEN 'paid' ELSE 'partially_paid' END
  WHERE id = p_bill_id;
  PERFORM public.write_audit(
    v_note.company_id, 'supplier_credit.allocated', 'supplier_credit_allocation', v_id::text, NULL,
    jsonb_build_object('credit_note_id', p_credit_note_id, 'bill_id', p_bill_id, 'amount', p_amount)
  );
  RETURN jsonb_build_object('outcome', 'posted', 'id', v_id, 'status', 'posted');
END;
$$;

CREATE OR REPLACE FUNCTION public.reverse_supplier_adjustment_result(
  p_adjustment_id uuid,
  p_reason text,
  p_idempotency_key text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_note public.supplier_adjustments%ROWTYPE;
  v_bill public.supplier_bills%ROWTYPE;
  v_key text;
  v_reversal uuid;
  v_alloc record;
BEGIN
  v_key := NULLIF(trim(COALESCE(p_idempotency_key, '')), '');
  SELECT * INTO v_note FROM public.supplier_adjustments WHERE id = p_adjustment_id FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('outcome', 'not_found', 'reason', 'supplier adjustment not found');
  END IF;
  PERFORM public.require_permission(v_note.company_id, 'ap.adjustment.reverse');
  IF v_note.status = 'reversed' AND (v_key IS NULL OR v_note.reversal_idempotency_key IS NOT DISTINCT FROM v_key) THEN
    RETURN jsonb_build_object('outcome', 'replayed', 'id', v_note.id, 'status', 'reversed');
  END IF;
  IF v_note.status <> 'posted' THEN
    RETURN jsonb_build_object('outcome', 'conflict', 'reason', 'only a posted adjustment can be reversed');
  END IF;
  IF p_reason IS NULL OR length(trim(p_reason)) = 0 THEN
    RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'adjustment reversal reason is required');
  END IF;
  IF v_note.bill_id IS NOT NULL THEN
    SELECT * INTO v_bill FROM public.supplier_bills WHERE id = v_note.bill_id FOR UPDATE;
    IF v_bill.status = 'reversed' THEN
      RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'linked bill is already reversed');
    END IF;
  END IF;

  FOR v_alloc IN
    SELECT * FROM public.supplier_credit_allocations
    WHERE credit_note_id = p_adjustment_id AND status = 'posted'
    FOR UPDATE
  LOOP
    SELECT * INTO v_bill FROM public.supplier_bills WHERE id = v_alloc.bill_id FOR UPDATE;
    IF v_bill.status = 'reversed' THEN
      RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'allocated bill is already reversed');
    END IF;
    UPDATE public.supplier_credit_allocations SET status = 'reversed' WHERE id = v_alloc.id;
    UPDATE public.supplier_bills
    SET outstanding_amount = outstanding_amount + v_alloc.amount,
        status = CASE WHEN outstanding_amount + v_alloc.amount = total THEN 'posted' ELSE 'partially_paid' END
    WHERE id = v_alloc.bill_id;
  END LOOP;

  v_reversal := public.ap_reverse_posted_journal(v_note.journal_id, 'ap.adjustment.reverse', trim(p_reason));

  IF v_note.bill_id IS NOT NULL AND v_note.adjustment_type = 'supplier_debit_note' THEN
    IF v_bill.outstanding_amount < v_note.total THEN
      RAISE EXCEPTION 'debit note reversal would reduce the bill below settled amounts';
    END IF;
    UPDATE public.supplier_bills
    SET outstanding_amount = outstanding_amount - v_note.total,
        status = CASE
          WHEN outstanding_amount - v_note.total = 0 THEN 'paid'
          WHEN outstanding_amount - v_note.total = total THEN 'posted'
          ELSE 'partially_paid'
        END
    WHERE id = v_note.bill_id;
  END IF;

  UPDATE public.supplier_adjustments
  SET status = 'reversed', outstanding_amount = 0, reversal_journal_id = v_reversal,
      reversal_idempotency_key = v_key, reversed_at = now()
  WHERE id = p_adjustment_id;
  PERFORM public.write_audit(
    v_note.company_id, 'supplier_adjustment.reversed', 'supplier_adjustment', p_adjustment_id::text, NULL,
    jsonb_build_object('reason', trim(p_reason), 'reversal_journal_id', v_reversal)
  );
  RETURN jsonb_build_object('outcome', 'reversed', 'id', p_adjustment_id, 'journal_id', v_reversal, 'status', 'reversed');
END;
$$;

CREATE OR REPLACE FUNCTION public.post_supplier_bill_result(
  p_bill_id uuid,
  p_idempotency_key text DEFAULT NULL,
  p_credit_override boolean DEFAULT false,
  p_override_reason text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
DECLARE
  v_bill public.supplier_bills%ROWTYPE;
  v_existing public.supplier_bills%ROWTYPE;
  v_settings public.ap_settings%ROWTYPE;
  v_po public.purchase_orders%ROWTYPE;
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
  IF NOT FOUND THEN
    RETURN jsonb_build_object('outcome', 'not_found', 'reason', 'supplier bill not found');
  END IF;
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
  IF v_bill.journal_id IS NOT NULL OR v_bill.status IN ('posted', 'partially_paid', 'paid', 'voided', 'reversed') THEN
    RETURN jsonb_build_object('outcome', 'conflict', 'id', v_bill.id, 'reason', 'supplier bill is already posted');
  END IF;
  IF v_bill.is_opening THEN
    RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'opening bills are posted with supplier opening balances');
  END IF;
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

  IF v_bill.purchase_order_id IS NOT NULL OR EXISTS (
    SELECT 1 FROM public.supplier_bill_lines WHERE bill_id = p_bill_id AND purchase_order_line_id IS NOT NULL
  ) THEN
    IF v_bill.purchase_order_id IS NULL THEN
      RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'purchase order bill is missing the purchase order');
    END IF;
    SELECT * INTO v_po FROM public.purchase_orders WHERE id = v_bill.purchase_order_id FOR UPDATE;
    IF NOT FOUND THEN
      RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'purchase order not found');
    END IF;
    IF v_po.company_id <> v_bill.company_id THEN
      RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'purchase order does not belong to this company');
    END IF;
    IF v_po.supplier_id <> v_bill.supplier_id THEN
      RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'purchase order supplier does not match the bill');
    END IF;
    IF v_po.status NOT IN ('approved', 'sent', 'partially_received', 'fully_received', 'partially_invoiced', 'fully_invoiced') THEN
      RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'purchase order is not open for invoicing');
    END IF;
    FOR v_item IN SELECT * FROM public.supplier_bill_lines WHERE bill_id = p_bill_id ORDER BY line_number LOOP
      IF v_item.purchase_order_line_id IS NULL THEN
        RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'purchase order bill line is missing the order line');
      END IF;
      SELECT * INTO v_po_line FROM public.purchase_order_lines WHERE id = v_item.purchase_order_line_id FOR UPDATE;
      IF NOT FOUND THEN
        RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'purchase order line not found');
      END IF;
      IF v_po_line.purchase_order_id <> v_po.id OR v_po_line.company_id <> v_bill.company_id THEN
        RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'purchase order line does not belong to this bill');
      END IF;
      IF v_po_line.invoiced_quantity + v_item.quantity > v_po_line.received_quantity THEN
        RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'bill quantity exceeds the received quantity');
      END IF;
    END LOOP;
  END IF;

  PERFORM public.assert_supplier_credit(
    v_bill.company_id, v_bill.supplier_id, v_bill.functional_total, p_credit_override, p_override_reason
  );
  v_settings := public.ap_settings_for(v_bill.company_id);
  IF v_bill.tax_total > 0 AND v_settings.input_tax_account_id IS NULL THEN
    RAISE EXCEPTION 'input tax account mapping is missing';
  END IF;

  IF v_bill.purchase_order_id IS NOT NULL THEN
    FOR v_item IN SELECT * FROM public.supplier_bill_lines WHERE bill_id = p_bill_id LOOP
      UPDATE public.purchase_order_lines
      SET invoiced_quantity = invoiced_quantity + v_item.quantity
      WHERE id = v_item.purchase_order_line_id
        AND purchase_order_id = v_bill.purchase_order_id
        AND company_id = v_bill.company_id;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'purchase order line does not belong to this bill';
      END IF;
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

CREATE OR REPLACE FUNCTION public.reverse_supplier_bill_result(
  p_bill_id uuid,
  p_reason text,
  p_idempotency_key text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_bill public.supplier_bills%ROWTYPE;
  v_key text;
  v_reversal uuid;
  v_item record;
BEGIN
  v_key := NULLIF(trim(COALESCE(p_idempotency_key, '')), '');
  SELECT * INTO v_bill FROM public.supplier_bills WHERE id = p_bill_id FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('outcome', 'not_found', 'reason', 'supplier bill not found');
  END IF;
  PERFORM public.require_permission(v_bill.company_id, 'ap.bill.reverse');
  IF v_bill.status = 'reversed' AND (v_key IS NULL OR v_bill.reversal_idempotency_key IS NOT DISTINCT FROM v_key) THEN
    RETURN jsonb_build_object('outcome', 'replayed', 'id', v_bill.id, 'status', 'reversed', 'journal_id', v_bill.reversal_journal_id);
  END IF;
  IF v_bill.status NOT IN ('posted', 'partially_paid', 'paid', 'overdue') THEN
    RETURN jsonb_build_object('outcome', 'conflict', 'reason', 'only a posted bill can be reversed');
  END IF;
  IF p_reason IS NULL OR length(trim(p_reason)) = 0 THEN
    RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'bill reversal reason is required');
  END IF;
  IF v_bill.is_opening THEN
    RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'opening bills are reversed with the opening batch');
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.supplier_payment_allocations
    WHERE bill_id = p_bill_id AND status = 'posted'
  ) THEN
    RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'bill has a payment allocation and cannot be reversed');
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.supplier_credit_allocations
    WHERE bill_id = p_bill_id AND status = 'posted'
  ) THEN
    RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'bill has a credit-note allocation and cannot be reversed');
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.supplier_adjustments
    WHERE bill_id = p_bill_id AND status = 'posted'
  ) THEN
    RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'bill has a posted adjustment and cannot be reversed');
  END IF;
  IF v_bill.outstanding_amount <> v_bill.total THEN
    RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'bill balance has changed and cannot be reversed');
  END IF;

  IF v_bill.purchase_order_id IS NOT NULL THEN
    PERFORM 1 FROM public.purchase_orders WHERE id = v_bill.purchase_order_id FOR UPDATE;
    FOR v_item IN SELECT * FROM public.supplier_bill_lines WHERE bill_id = p_bill_id LOOP
      UPDATE public.purchase_order_lines
      SET invoiced_quantity = invoiced_quantity - v_item.quantity
      WHERE id = v_item.purchase_order_line_id
        AND purchase_order_id = v_bill.purchase_order_id
        AND invoiced_quantity >= v_item.quantity;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'purchase order invoiced quantity cannot be restored';
      END IF;
    END LOOP;
  END IF;

  v_reversal := public.ap_reverse_posted_journal(v_bill.journal_id, 'ap.bill.reverse', trim(p_reason));
  UPDATE public.supplier_bills
  SET status = 'reversed', outstanding_amount = 0, reversal_journal_id = v_reversal,
      reversal_idempotency_key = v_key, reversed_at = now()
  WHERE id = p_bill_id;
  IF v_bill.purchase_order_id IS NOT NULL THEN
    PERFORM public.refresh_purchase_order_status(v_bill.purchase_order_id);
  END IF;
  PERFORM public.write_audit(
    v_bill.company_id, 'supplier_bill.reversed', 'supplier_bill', p_bill_id::text,
    jsonb_build_object('status', v_bill.status, 'journal_id', v_bill.journal_id),
    jsonb_build_object('status', 'reversed', 'reason', trim(p_reason), 'reversal_journal_id', v_reversal)
  );
  RETURN jsonb_build_object('outcome', 'reversed', 'id', p_bill_id, 'journal_id', v_reversal, 'status', 'reversed');
END;
$$;

CREATE OR REPLACE FUNCTION public.ap_refresh_requisition_conversion(p_requisition_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_remaining numeric(20,4);
  v_converted numeric(20,4);
BEGIN
  SELECT COALESCE(sum(quantity - converted_quantity), 0), COALESCE(sum(converted_quantity), 0)
    INTO v_remaining, v_converted
  FROM public.purchase_requisition_lines
  WHERE requisition_id = p_requisition_id;
  UPDATE public.purchase_requisitions
  SET status = CASE
    WHEN v_converted > 0 AND v_remaining = 0 THEN 'converted_to_po'
    WHEN v_converted > 0 THEN 'partially_converted'
    ELSE status
  END
  WHERE id = p_requisition_id
    AND status IN ('approved', 'partially_converted', 'converted_to_po');
END;
$$;

CREATE OR REPLACE FUNCTION public.create_purchase_order(
  p_company_id uuid,
  p_supplier_id uuid,
  p_order_date date,
  p_lines jsonb,
  p_currency text DEFAULT 'MYR',
  p_exchange_rate numeric DEFAULT 1,
  p_requisition_id uuid DEFAULT NULL,
  p_idempotency_key text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
DECLARE
  v_id uuid;
  v_item jsonb;
  v_line integer := 0;
  v_supplier public.suppliers%ROWTYPE;
  v_req public.purchase_requisitions%ROWTYPE;
  v_req_line public.purchase_requisition_lines%ROWTYPE;
  v_net numeric(20,4);
  v_subtotal numeric(20,4) := 0;
  v_qty numeric(20,4);
  v_key text;
  v_hash text;
  v_existing public.purchase_requisition_conversions%ROWTYPE;
BEGIN
  PERFORM public.require_permission(p_company_id, 'ap.po.create');
  v_supplier := public.ap_require_supplier(p_company_id, p_supplier_id);
  IF p_currency <> 'MYR' AND COALESCE(p_exchange_rate, 1) = 1 THEN
    RAISE EXCEPTION 'foreign currency purchase order requires an exchange rate';
  END IF;
  IF jsonb_typeof(p_lines) <> 'array' OR jsonb_array_length(p_lines) < 1 THEN
    RAISE EXCEPTION 'purchase order requires at least one line';
  END IF;
  v_key := NULLIF(trim(COALESCE(p_idempotency_key, '')), '');
  v_hash := encode(digest(COALESCE(p_requisition_id::text, '') || '|' || p_supplier_id::text || '|' || p_lines::text, 'sha256'), 'hex');

  IF p_requisition_id IS NOT NULL THEN
    SELECT * INTO v_req FROM public.purchase_requisitions WHERE id = p_requisition_id FOR UPDATE;
    IF NOT FOUND OR v_req.company_id <> p_company_id THEN
      RAISE EXCEPTION 'requisition does not belong to this company';
    END IF;
    IF v_req.status NOT IN ('approved', 'partially_converted') THEN
      RAISE EXCEPTION 'requisition is not open for conversion';
    END IF;
    IF v_key IS NOT NULL THEN
      PERFORM pg_advisory_xact_lock(hashtext(p_company_id::text), hashtext('po-conv:' || v_key));
      SELECT * INTO v_existing FROM public.purchase_requisition_conversions
      WHERE company_id = p_company_id AND idempotency_key = v_key;
      IF FOUND THEN
        IF v_existing.request_hash = v_hash THEN
          RETURN v_existing.purchase_order_id;
        END IF;
        RAISE EXCEPTION 'requisition conversion idempotency conflict';
      END IF;
    END IF;
  END IF;

  INSERT INTO public.purchase_orders (
    company_id, supplier_id, requisition_id, order_date, currency, exchange_rate, payment_term_days, created_by
  ) VALUES (
    p_company_id, p_supplier_id, p_requisition_id, p_order_date, p_currency, COALESCE(p_exchange_rate, 1),
    v_supplier.payment_term_days, auth.uid()
  ) RETURNING id INTO v_id;

  FOR v_item IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
    v_line := v_line + 1;
    v_qty := (v_item ->> 'quantity')::numeric;
    IF p_requisition_id IS NOT NULL THEN
      IF NULLIF(v_item ->> 'requisition_line_id', '') IS NULL THEN
        RAISE EXCEPTION 'requisition conversion requires a requisition line';
      END IF;
      SELECT * INTO v_req_line
      FROM public.purchase_requisition_lines
      WHERE id = (v_item ->> 'requisition_line_id')::uuid
      FOR UPDATE;
      IF NOT FOUND OR v_req_line.requisition_id <> p_requisition_id OR v_req_line.company_id <> p_company_id THEN
        RAISE EXCEPTION 'requisition line does not belong to this requisition';
      END IF;
      IF v_req_line.converted_quantity + v_qty > v_req_line.quantity THEN
        RAISE EXCEPTION 'conversion exceeds the remaining requisition quantity';
      END IF;
      UPDATE public.purchase_requisition_lines
      SET converted_quantity = converted_quantity + v_qty
      WHERE id = v_req_line.id;
    END IF;
    v_net := round(v_qty * (v_item ->> 'unit_price')::numeric, 4)
      - COALESCE((v_item ->> 'discount_amount')::numeric, 0);
    INSERT INTO public.purchase_order_lines (
      company_id, purchase_order_id, requisition_line_id, line_number, description, quantity, unit_price, discount_amount, tax_code_id
    ) VALUES (
      p_company_id, v_id, NULLIF(v_item ->> 'requisition_line_id', '')::uuid, v_line, v_item ->> 'description',
      v_qty, (v_item ->> 'unit_price')::numeric,
      COALESCE((v_item ->> 'discount_amount')::numeric, 0), NULLIF(v_item ->> 'tax_code_id', '')::uuid
    );
    v_subtotal := v_subtotal + v_net;
  END LOOP;
  UPDATE public.purchase_orders SET subtotal = v_subtotal, total = v_subtotal WHERE id = v_id;

  IF p_requisition_id IS NOT NULL THEN
    INSERT INTO public.purchase_requisition_conversions (
      company_id, requisition_id, purchase_order_id, idempotency_key, request_hash, created_by
    ) VALUES (p_company_id, p_requisition_id, v_id, v_key, v_hash, auth.uid());
    PERFORM public.ap_refresh_requisition_conversion(p_requisition_id);
    PERFORM public.write_audit(
      p_company_id, 'requisition.converted', 'purchase_requisition', p_requisition_id::text, NULL,
      jsonb_build_object('purchase_order_id', v_id, 'idempotency_key', v_key)
    );
  END IF;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.convert_purchase_requisition_result(
  p_requisition_id uuid,
  p_supplier_id uuid,
  p_order_date date,
  p_lines jsonb,
  p_idempotency_key text,
  p_currency text DEFAULT 'MYR',
  p_exchange_rate numeric DEFAULT 1
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, extensions, pg_temp
AS $$
DECLARE
  v_req public.purchase_requisitions%ROWTYPE;
  v_po uuid;
  v_existing public.purchase_requisition_conversions%ROWTYPE;
  v_hash text;
BEGIN
  SELECT * INTO v_req FROM public.purchase_requisitions WHERE id = p_requisition_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('outcome', 'not_found', 'reason', 'requisition not found');
  END IF;
  PERFORM public.require_permission(v_req.company_id, 'ap.po.create');
  IF p_idempotency_key IS NULL OR length(trim(p_idempotency_key)) = 0 THEN
    RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'conversion idempotency key is required');
  END IF;
  v_hash := encode(digest(p_requisition_id::text || '|' || p_supplier_id::text || '|' || p_lines::text, 'sha256'), 'hex');
  SELECT * INTO v_existing FROM public.purchase_requisition_conversions
  WHERE company_id = v_req.company_id AND idempotency_key = trim(p_idempotency_key);
  IF FOUND THEN
    IF v_existing.request_hash = v_hash THEN
      RETURN jsonb_build_object('outcome', 'replayed', 'id', v_existing.purchase_order_id);
    END IF;
    RETURN jsonb_build_object('outcome', 'conflict', 'reason', 'requisition conversion idempotency conflict');
  END IF;
  v_po := public.create_purchase_order(
    v_req.company_id, p_supplier_id, p_order_date, p_lines, p_currency, p_exchange_rate, p_requisition_id, trim(p_idempotency_key)
  );
  RETURN jsonb_build_object('outcome', 'created', 'id', v_po, 'requisition_id', p_requisition_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.update_purchase_requisition(
  p_requisition_id uuid,
  p_lines jsonb,
  p_description text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_req public.purchase_requisitions%ROWTYPE;
  v_item jsonb;
  v_line integer := 0;
  v_amount numeric(20,4);
  v_total numeric(20,4) := 0;
BEGIN
  SELECT * INTO v_req FROM public.purchase_requisitions WHERE id = p_requisition_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'requisition not found'; END IF;
  PERFORM public.require_permission(v_req.company_id, 'ap.requisition.create');
  IF v_req.status <> 'draft' THEN RAISE EXCEPTION 'only a draft requisition can be updated'; END IF;
  IF jsonb_typeof(p_lines) <> 'array' OR jsonb_array_length(p_lines) < 1 THEN
    RAISE EXCEPTION 'requisition requires at least one line';
  END IF;
  DELETE FROM public.purchase_requisition_lines WHERE requisition_id = p_requisition_id;
  FOR v_item IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
    v_line := v_line + 1;
    v_amount := round((v_item ->> 'quantity')::numeric * (v_item ->> 'estimated_unit_price')::numeric, 4);
    INSERT INTO public.purchase_requisition_lines (
      company_id, requisition_id, line_number, description, quantity, unit_of_measure, estimated_unit_price, estimated_amount
    ) VALUES (
      v_req.company_id, p_requisition_id, v_line, v_item ->> 'description', (v_item ->> 'quantity')::numeric,
      COALESCE(v_item ->> 'unit_of_measure', 'unit'), (v_item ->> 'estimated_unit_price')::numeric, v_amount
    );
    v_total := v_total + v_amount;
  END LOOP;
  UPDATE public.purchase_requisitions
  SET estimated_amount = v_total, description = COALESCE(p_description, description)
  WHERE id = p_requisition_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.submit_purchase_order(p_purchase_order_id uuid)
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
  PERFORM public.require_permission(v_po.company_id, 'ap.po.submit');
  IF v_po.status <> 'draft' THEN RAISE EXCEPTION 'only a draft purchase order can be submitted'; END IF;
  UPDATE public.purchase_orders
  SET status = CASE
    WHEN public.ap_requires_approval(v_po.company_id, 'purchase_order', v_po.total) THEN 'pending_approval'
    ELSE 'submitted'
  END
  WHERE id = p_purchase_order_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.update_purchase_order(
  p_purchase_order_id uuid,
  p_lines jsonb
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_po public.purchase_orders%ROWTYPE;
  v_item jsonb;
  v_line integer := 0;
  v_net numeric(20,4);
  v_subtotal numeric(20,4) := 0;
BEGIN
  SELECT * INTO v_po FROM public.purchase_orders WHERE id = p_purchase_order_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'purchase order not found'; END IF;
  PERFORM public.require_permission(v_po.company_id, 'ap.po.create');
  IF v_po.status <> 'draft' THEN RAISE EXCEPTION 'only a draft purchase order can be updated'; END IF;
  IF v_po.requisition_id IS NOT NULL THEN
    RAISE EXCEPTION 'a requisition purchase order cannot be rewritten';
  END IF;
  DELETE FROM public.purchase_order_lines WHERE purchase_order_id = p_purchase_order_id;
  FOR v_item IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
    v_line := v_line + 1;
    v_net := round((v_item ->> 'quantity')::numeric * (v_item ->> 'unit_price')::numeric, 4)
      - COALESCE((v_item ->> 'discount_amount')::numeric, 0);
    INSERT INTO public.purchase_order_lines (
      company_id, purchase_order_id, line_number, description, quantity, unit_price, discount_amount
    ) VALUES (
      v_po.company_id, p_purchase_order_id, v_line, v_item ->> 'description',
      (v_item ->> 'quantity')::numeric, (v_item ->> 'unit_price')::numeric,
      COALESCE((v_item ->> 'discount_amount')::numeric, 0)
    );
    v_subtotal := v_subtotal + v_net;
  END LOOP;
  UPDATE public.purchase_orders SET subtotal = v_subtotal, total = v_subtotal WHERE id = p_purchase_order_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.cancel_purchase_order(p_purchase_order_id uuid, p_reason text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_po public.purchase_orders%ROWTYPE;
  v_line record;
BEGIN
  SELECT * INTO v_po FROM public.purchase_orders WHERE id = p_purchase_order_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'purchase order not found'; END IF;
  PERFORM public.require_permission(v_po.company_id, 'ap.po.cancel');
  IF v_po.status IN ('cancelled', 'closed', 'fully_received', 'partially_received', 'partially_invoiced', 'fully_invoiced') THEN
    RAISE EXCEPTION 'purchase order cannot be cancelled';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.purchase_order_lines
    WHERE purchase_order_id = p_purchase_order_id AND (received_quantity > 0 OR invoiced_quantity > 0)
  ) THEN
    RAISE EXCEPTION 'purchase order with receipts or bills cannot be cancelled';
  END IF;
  IF p_reason IS NULL OR length(trim(p_reason)) = 0 THEN
    RAISE EXCEPTION 'purchase order cancellation reason is required';
  END IF;
  IF v_po.requisition_id IS NOT NULL THEN
    PERFORM 1 FROM public.purchase_requisitions WHERE id = v_po.requisition_id FOR UPDATE;
    FOR v_line IN SELECT * FROM public.purchase_order_lines WHERE purchase_order_id = p_purchase_order_id LOOP
      IF v_line.requisition_line_id IS NOT NULL THEN
        UPDATE public.purchase_requisition_lines
        SET converted_quantity = converted_quantity - v_line.quantity
        WHERE id = v_line.requisition_line_id AND converted_quantity >= v_line.quantity;
      END IF;
    END LOOP;
    UPDATE public.purchase_requisitions
    SET status = CASE
      WHEN EXISTS (
        SELECT 1 FROM public.purchase_requisition_lines
        WHERE requisition_id = v_po.requisition_id AND converted_quantity > 0
      ) THEN 'partially_converted'
      ELSE 'approved'
    END
    WHERE id = v_po.requisition_id;
  END IF;
  UPDATE public.purchase_orders SET status = 'cancelled' WHERE id = p_purchase_order_id;
  PERFORM public.write_audit(
    v_po.company_id, 'purchase_order.cancelled', 'purchase_order', p_purchase_order_id::text, NULL,
    jsonb_build_object('reason', trim(p_reason))
  );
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

  INSERT INTO public.supplier_payment_allocations (company_id, payment_id, bill_id, amount, idempotency_key, allocated_on)
  VALUES (v_payment.company_id, p_payment_id, p_bill_id, p_amount, v_key, v_payment.payment_date)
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
  PERFORM public.ap_reverse_posted_journal(v_alloc.journal_id, 'ap.payment.allocate', 'supplier payment unallocation');
  UPDATE public.supplier_payment_allocations
  SET status = 'unallocated', unallocated_at = now()
  WHERE id = p_allocation_id;
  UPDATE public.supplier_payments SET unallocated_amount = unallocated_amount + v_alloc.amount WHERE id = v_alloc.payment_id;
  IF v_alloc.bill_id IS NOT NULL THEN
    UPDATE public.supplier_bills
    SET outstanding_amount = outstanding_amount + v_alloc.amount,
        status = CASE WHEN outstanding_amount + v_alloc.amount = total THEN 'posted' ELSE 'partially_paid' END
    WHERE id = v_alloc.bill_id AND status <> 'reversed';
  END IF;
  PERFORM public.write_audit(
    v_alloc.company_id, 'supplier_payment.unallocated', 'supplier_payment_allocation', p_allocation_id::text, NULL,
    jsonb_build_object('amount', v_alloc.amount)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.ap_bill_open_as_of(p_bill_id uuid, p_as_of date)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_bill public.supplier_bills%ROWTYPE;
  v_open numeric(20,4);
BEGIN
  SELECT * INTO v_bill FROM public.supplier_bills WHERE id = p_bill_id;
  IF NOT FOUND OR v_bill.supplier_invoice_date > p_as_of THEN
    RETURN 0;
  END IF;
  IF v_bill.status IN ('draft', 'submitted', 'pending_approval', 'approved', 'voided') THEN
    RETURN 0;
  END IF;
  IF v_bill.status = 'reversed' AND COALESCE(v_bill.reversed_at::date, v_bill.supplier_invoice_date) <= p_as_of THEN
    RETURN 0;
  END IF;
  IF v_bill.journal_id IS NULL AND NOT v_bill.is_opening THEN
    RETURN 0;
  END IF;

  v_open := v_bill.total;
  v_open := v_open + COALESCE((
    SELECT sum(a.total) FROM public.supplier_adjustments a
    WHERE a.bill_id = p_bill_id AND a.adjustment_type = 'supplier_debit_note'
      AND a.adjustment_date <= p_as_of
      AND (a.status = 'posted' OR (a.status = 'reversed' AND a.reversed_at::date > p_as_of))
  ), 0);
  v_open := v_open - COALESCE((
    SELECT sum(a.amount) FROM public.supplier_payment_allocations a
    JOIN public.supplier_payments p ON p.id = a.payment_id
    WHERE a.bill_id = p_bill_id
      AND COALESCE(a.allocated_on, p.payment_date) <= p_as_of
      AND (a.status = 'posted' OR (a.status = 'unallocated' AND a.unallocated_at::date > p_as_of))
  ), 0);
  v_open := v_open - COALESCE((
    SELECT sum(c.amount) FROM public.supplier_credit_allocations c
    JOIN public.supplier_adjustments n ON n.id = c.credit_note_id
    WHERE c.bill_id = p_bill_id
      AND c.allocated_on <= p_as_of
      AND (c.status = 'posted' OR (n.status = 'reversed' AND n.reversed_at::date > p_as_of))
  ), 0);
  IF v_open < 0 THEN
    RETURN 0;
  END IF;
  RETURN v_open;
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
  unallocated_advances numeric,
  gross_outstanding numeric,
  unallocated_credits numeric,
  allocated_credits numeric,
  net_ap_exposure numeric
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  PERFORM public.require_permission(p_company_id, 'ap.report.read');
  RETURN QUERY
  WITH bill_items AS (
    SELECT b.supplier_id, b.due_date,
           public.ap_bill_open_as_of(b.id, p_as_of) AS outstanding_amount,
           round(public.ap_bill_open_as_of(b.id, p_as_of) * b.exchange_rate, 4) AS functional_amount
    FROM public.supplier_bills b
    WHERE b.company_id = p_company_id
      AND b.supplier_invoice_date <= p_as_of
  ),
  debit_items AS (
    SELECT a.supplier_id, a.adjustment_date AS due_date, a.outstanding_amount,
           round(a.outstanding_amount * a.exchange_rate, 4) AS functional_amount
    FROM public.supplier_adjustments a
    WHERE a.company_id = p_company_id
      AND a.adjustment_type = 'supplier_debit_note'
      AND a.bill_id IS NULL
      AND a.adjustment_date <= p_as_of
      AND (a.status = 'posted' OR (a.status = 'reversed' AND a.reversed_at::date > p_as_of))
      AND a.outstanding_amount > 0
  ),
  open_items AS (
    SELECT * FROM bill_items WHERE outstanding_amount > 0
    UNION ALL
    SELECT * FROM debit_items
  ),
  credits AS (
    SELECT a.supplier_id,
           COALESCE(sum(round(GREATEST(a.total - COALESCE((
             SELECT sum(c.amount) FROM public.supplier_credit_allocations c
             WHERE c.credit_note_id = a.id AND c.allocated_on <= p_as_of AND c.status = 'posted'
           ), 0), 0) * a.exchange_rate, 4)), 0) AS unallocated_functional,
           COALESCE(sum(GREATEST(a.total - COALESCE((
             SELECT sum(c.amount) FROM public.supplier_credit_allocations c
             WHERE c.credit_note_id = a.id AND c.allocated_on <= p_as_of AND c.status = 'posted'
           ), 0), 0)), 0) AS unallocated_document
    FROM public.supplier_adjustments a
    WHERE a.company_id = p_company_id
      AND a.adjustment_type = 'supplier_credit_note'
      AND a.adjustment_date <= p_as_of
      AND a.bill_id IS NULL
      AND (a.status = 'posted' OR (a.status = 'reversed' AND COALESCE(a.reversed_at::date, a.adjustment_date) > p_as_of))
    GROUP BY a.supplier_id
  ),
  allocated AS (
    SELECT n.supplier_id, COALESCE(sum(c.amount), 0) AS allocated_amount
    FROM public.supplier_credit_allocations c
    JOIN public.supplier_adjustments n ON n.id = c.credit_note_id
    WHERE c.company_id = p_company_id
      AND c.allocated_on <= p_as_of
      AND c.status = 'posted'
      AND n.status = 'posted'
    GROUP BY n.supplier_id
  )
  SELECT s.id, s.supplier_code,
    COALESCE(sum(CASE WHEN p_as_of <= i.due_date THEN i.outstanding_amount ELSE 0 END), 0),
    COALESCE(sum(CASE WHEN p_as_of - i.due_date BETWEEN 1 AND 30 THEN i.outstanding_amount ELSE 0 END), 0),
    COALESCE(sum(CASE WHEN p_as_of - i.due_date BETWEEN 31 AND 60 THEN i.outstanding_amount ELSE 0 END), 0),
    COALESCE(sum(CASE WHEN p_as_of - i.due_date BETWEEN 61 AND 90 THEN i.outstanding_amount ELSE 0 END), 0),
    COALESCE(sum(CASE WHEN p_as_of - i.due_date > 90 THEN i.outstanding_amount ELSE 0 END), 0),
    COALESCE(sum(i.outstanding_amount), 0) - COALESCE(max(cr.unallocated_document), 0),
    COALESCE(sum(i.functional_amount), 0) - COALESCE(max(cr.unallocated_functional), 0),
    COALESCE((
      SELECT sum(round(p.unallocated_amount * p.exchange_rate, 4))
      FROM public.supplier_payments p
      WHERE p.company_id = p_company_id AND p.supplier_id = s.id AND p.status = 'posted'
        AND p.payment_date <= p_as_of AND p.unallocated_amount > 0
    ), 0),
    COALESCE(sum(i.functional_amount), 0),
    COALESCE(max(cr.unallocated_functional), 0),
    COALESCE(max(al.allocated_amount), 0),
    COALESCE(sum(i.functional_amount), 0) - COALESCE(max(cr.unallocated_functional), 0)
  FROM public.suppliers s
  LEFT JOIN open_items i ON i.supplier_id = s.id
  LEFT JOIN credits cr ON cr.supplier_id = s.id
  LEFT JOIN allocated al ON al.supplier_id = s.id
  WHERE s.company_id = p_company_id
  GROUP BY s.id, s.supplier_code;
END;
$$;

CREATE OR REPLACE FUNCTION public.reverse_supplier_opening_balances_result(p_batch_id uuid, p_reason text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_batch public.supplier_opening_batches%ROWTYPE;
  v_item record;
  v_reversal uuid;
BEGIN
  SELECT * INTO v_batch FROM public.supplier_opening_batches WHERE id = p_batch_id FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('outcome', 'not_found', 'reason', 'opening batch not found');
  END IF;
  PERFORM public.require_permission(v_batch.company_id, 'ap.opening_balance.reverse');
  IF v_batch.status = 'reversed' THEN
    RETURN jsonb_build_object('outcome', 'replayed', 'id', v_batch.id, 'status', 'reversed');
  END IF;
  IF v_batch.status <> 'posted' THEN
    RETURN jsonb_build_object('outcome', 'conflict', 'reason', 'only posted opening balances can be reversed');
  END IF;
  IF p_reason IS NULL OR length(trim(p_reason)) = 0 THEN
    RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'opening reversal reason is required');
  END IF;
  FOR v_item IN SELECT * FROM public.supplier_opening_items WHERE batch_id = p_batch_id LOOP
    IF EXISTS (
      SELECT 1 FROM public.supplier_bills b
      WHERE b.id = v_item.bill_id AND (b.outstanding_amount <> b.total OR b.status = 'reversed')
    ) OR EXISTS (
      SELECT 1 FROM public.supplier_payment_allocations a WHERE a.bill_id = v_item.bill_id AND a.status = 'posted'
    ) THEN
      RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'opening bill has a settlement and cannot be reversed');
    END IF;
  END LOOP;
  IF v_batch.journal_id IS NOT NULL AND EXISTS (
    SELECT 1 FROM public.journal_entries WHERE id = v_batch.journal_id AND source_type = 'ap_opening_balance' AND status = 'posted'
  ) THEN
    v_reversal := public.ap_reverse_posted_journal(v_batch.journal_id, 'ap.opening_balance.reverse', trim(p_reason));
  END IF;
  UPDATE public.supplier_bills
  SET status = 'reversed', outstanding_amount = 0, reversed_at = now()
  WHERE id IN (SELECT bill_id FROM public.supplier_opening_items WHERE batch_id = p_batch_id);
  UPDATE public.supplier_opening_batches
  SET status = 'reversed', reversal_journal_id = v_reversal
  WHERE id = p_batch_id;
  PERFORM public.write_audit(
    v_batch.company_id, 'ap_opening.reversed', 'supplier_opening_batch', p_batch_id::text, NULL,
    jsonb_build_object('reason', trim(p_reason))
  );
  RETURN jsonb_build_object('outcome', 'reversed', 'id', p_batch_id, 'journal_id', v_reversal, 'status', 'reversed');
END;
$$;

CREATE OR REPLACE FUNCTION public.reverse_goods_received_note_result(p_grn_id uuid, p_reason text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_grn public.goods_received_notes%ROWTYPE;
BEGIN
  SELECT * INTO v_grn FROM public.goods_received_notes WHERE id = p_grn_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('outcome', 'not_found', 'reason', 'goods received note not found');
  END IF;
  IF v_grn.status = 'reversed' THEN
    RETURN jsonb_build_object('outcome', 'replayed', 'id', p_grn_id, 'status', 'reversed');
  END IF;
  PERFORM public.reverse_goods_received_note(p_grn_id, p_reason);
  RETURN jsonb_build_object('outcome', 'reversed', 'id', p_grn_id, 'status', 'reversed');
END;
$$;

CREATE OR REPLACE FUNCTION public.unallocate_supplier_payment_result(p_allocation_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_alloc public.supplier_payment_allocations%ROWTYPE;
BEGIN
  SELECT * INTO v_alloc FROM public.supplier_payment_allocations WHERE id = p_allocation_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('outcome', 'not_found', 'reason', 'allocation not found');
  END IF;
  IF v_alloc.status <> 'posted' THEN
    RETURN jsonb_build_object('outcome', 'replayed', 'id', p_allocation_id, 'status', v_alloc.status);
  END IF;
  PERFORM public.unallocate_supplier_payment(p_allocation_id);
  RETURN jsonb_build_object('outcome', 'reversed', 'id', p_allocation_id, 'status', 'unallocated');
END;
$$;

CREATE OR REPLACE FUNCTION public.reverse_supplier_payment_result(p_payment_id uuid, p_reason text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_payment public.supplier_payments%ROWTYPE;
BEGIN
  SELECT * INTO v_payment FROM public.supplier_payments WHERE id = p_payment_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('outcome', 'not_found', 'reason', 'supplier payment not found');
  END IF;
  IF v_payment.status = 'reversed' THEN
    RETURN jsonb_build_object('outcome', 'replayed', 'id', p_payment_id, 'status', 'reversed');
  END IF;
  PERFORM public.reverse_supplier_payment(p_payment_id, p_reason);
  RETURN jsonb_build_object('outcome', 'reversed', 'id', p_payment_id, 'status', 'reversed');
END;
$$;
