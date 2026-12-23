-- Phase 3.1 AP accounting hardening.
-- Migrations 202612230001 through 202612230021 are not modified.
-- Reversal journals use a reversal effective date. Original posted journals stay immutable.

ALTER TABLE public.supplier_bills ADD COLUMN IF NOT EXISTS reversed_on date;
ALTER TABLE public.supplier_adjustments ADD COLUMN IF NOT EXISTS reversed_on date;
ALTER TABLE public.supplier_payments ADD COLUMN IF NOT EXISTS reversed_on date;
ALTER TABLE public.supplier_payments ADD COLUMN IF NOT EXISTS reversed_at timestamptz;
ALTER TABLE public.supplier_opening_batches ADD COLUMN IF NOT EXISTS reversed_on date;

UPDATE public.supplier_bills SET reversed_on = reversed_at::date WHERE status = 'reversed' AND reversed_on IS NULL;
UPDATE public.supplier_adjustments SET reversed_on = reversed_at::date WHERE status = 'reversed' AND reversed_on IS NULL;

DROP FUNCTION IF EXISTS public.ap_reverse_posted_journal(uuid, text, text);

CREATE OR REPLACE FUNCTION public.ap_reverse_posted_journal(
  p_journal_id uuid,
  p_permission text,
  p_reason text,
  p_reversal_date date DEFAULT CURRENT_DATE
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_original public.journal_entries%ROWTYPE;
  v_reversal_id uuid;
BEGIN
  SELECT * INTO v_original FROM public.journal_entries WHERE id = p_journal_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'journal not found'; END IF;
  PERFORM public.require_permission(v_original.company_id, p_permission);
  IF v_original.status <> 'posted' THEN
    RAISE EXCEPTION 'only a posted journal can be reversed';
  END IF;
  IF p_reversal_date IS NULL OR p_reversal_date < v_original.journal_date THEN
    RAISE EXCEPTION 'reversal date cannot be before the original journal date';
  END IF;
  INSERT INTO public.journal_entries (
    company_id, journal_date, description, source_type, source_id, status, reversal_of_id, created_by
  ) VALUES (
    v_original.company_id, p_reversal_date, 'Reversal: ' || trim(p_reason), 'reversal', v_original.id, 'draft', v_original.id, auth.uid()
  ) RETURNING id INTO v_reversal_id;
  INSERT INTO public.journal_lines (company_id, journal_id, line_number, account_id, description, debit, credit)
  SELECT company_id, v_reversal_id, line_number, account_id, description, credit, debit
  FROM public.journal_lines WHERE journal_id = v_original.id ORDER BY line_number;
  PERFORM public.post_journal_authorized(v_reversal_id, p_permission, 'reversal');
  UPDATE public.journal_entries SET status = 'reversed' WHERE id = v_original.id AND status = 'posted';
  RETURN v_reversal_id;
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
  PERFORM public.ap_reverse_posted_journal(v_alloc.journal_id, 'ap.payment.allocate', 'supplier payment unallocation', CURRENT_DATE);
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
    jsonb_build_object('amount', v_alloc.amount, 'reversal_date', CURRENT_DATE)
  );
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
  IF CURRENT_DATE < v_payment.payment_date THEN
    RAISE EXCEPTION 'reversal date cannot be before the original journal date';
  END IF;
  FOR v_alloc IN
    SELECT id FROM public.supplier_payment_allocations WHERE payment_id = p_payment_id AND status = 'posted'
  LOOP
    PERFORM public.unallocate_supplier_payment(v_alloc.id);
  END LOOP;
  PERFORM public.ap_reverse_posted_journal(v_payment.journal_id, 'ap.payment.reverse', trim(p_reason), CURRENT_DATE);
  UPDATE public.supplier_payments
  SET status = 'reversed', unallocated_amount = 0, reversed_on = CURRENT_DATE, reversed_at = now()
  WHERE id = p_payment_id;
  PERFORM public.write_audit(
    v_payment.company_id, 'supplier_payment.reversed', 'supplier_payment', p_payment_id::text, NULL,
    jsonb_build_object('reason', trim(p_reason), 'reversed_on', CURRENT_DATE)
  );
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
  IF EXISTS (SELECT 1 FROM public.supplier_payment_allocations WHERE bill_id = p_bill_id AND status = 'posted') THEN
    RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'bill has a payment allocation and cannot be reversed');
  END IF;
  IF EXISTS (SELECT 1 FROM public.supplier_credit_allocations WHERE bill_id = p_bill_id AND status = 'posted') THEN
    RETURN jsonb_build_object('outcome', 'rejected', 'reason', 'bill has a credit-note allocation and cannot be reversed');
  END IF;
  IF EXISTS (SELECT 1 FROM public.supplier_adjustments WHERE bill_id = p_bill_id AND status = 'posted') THEN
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

  v_reversal := public.ap_reverse_posted_journal(v_bill.journal_id, 'ap.bill.reverse', trim(p_reason), CURRENT_DATE);
  UPDATE public.supplier_bills
  SET status = 'reversed', outstanding_amount = 0, reversal_journal_id = v_reversal,
      reversal_idempotency_key = v_key, reversed_at = now(), reversed_on = CURRENT_DATE
  WHERE id = p_bill_id;
  IF v_bill.purchase_order_id IS NOT NULL THEN
    PERFORM public.refresh_purchase_order_status(v_bill.purchase_order_id);
  END IF;
  PERFORM public.write_audit(
    v_bill.company_id, 'supplier_bill.reversed', 'supplier_bill', p_bill_id::text,
    jsonb_build_object('status', v_bill.status, 'journal_id', v_bill.journal_id),
    jsonb_build_object('status', 'reversed', 'reason', trim(p_reason), 'reversal_journal_id', v_reversal, 'reversed_on', CURRENT_DATE)
  );
  RETURN jsonb_build_object('outcome', 'reversed', 'id', p_bill_id, 'journal_id', v_reversal, 'status', 'reversed', 'reversed_on', CURRENT_DATE);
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

  v_reversal := public.ap_reverse_posted_journal(v_note.journal_id, 'ap.adjustment.reverse', trim(p_reason), CURRENT_DATE);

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
      reversal_idempotency_key = v_key, reversed_at = now(), reversed_on = CURRENT_DATE
  WHERE id = p_adjustment_id;
  PERFORM public.write_audit(
    v_note.company_id, 'supplier_adjustment.reversed', 'supplier_adjustment', p_adjustment_id::text, NULL,
    jsonb_build_object('reason', trim(p_reason), 'reversal_journal_id', v_reversal, 'reversed_on', CURRENT_DATE)
  );
  RETURN jsonb_build_object('outcome', 'reversed', 'id', p_adjustment_id, 'journal_id', v_reversal, 'status', 'reversed');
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
    v_reversal := public.ap_reverse_posted_journal(v_batch.journal_id, 'ap.opening_balance.reverse', trim(p_reason), CURRENT_DATE);
  END IF;
  UPDATE public.supplier_bills
  SET status = 'reversed', outstanding_amount = 0, reversed_at = now(), reversed_on = CURRENT_DATE
  WHERE id IN (SELECT bill_id FROM public.supplier_opening_items WHERE batch_id = p_batch_id);
  UPDATE public.supplier_opening_batches
  SET status = 'reversed', reversal_journal_id = v_reversal, reversed_on = CURRENT_DATE
  WHERE id = p_batch_id;
  PERFORM public.write_audit(
    v_batch.company_id, 'ap_opening.reversed', 'supplier_opening_batch', p_batch_id::text, NULL,
    jsonb_build_object('reason', trim(p_reason), 'reversed_on', CURRENT_DATE)
  );
  RETURN jsonb_build_object('outcome', 'reversed', 'id', p_batch_id, 'journal_id', v_reversal, 'status', 'reversed');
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
  IF v_bill.status = 'reversed' AND COALESCE(v_bill.reversed_on, v_bill.reversed_at::date, v_bill.supplier_invoice_date) <= p_as_of THEN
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
      AND (a.status = 'posted' OR (a.status = 'reversed' AND COALESCE(a.reversed_on, a.reversed_at::date) > p_as_of))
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
      AND (c.status = 'posted' OR (n.status = 'reversed' AND COALESCE(n.reversed_on, n.reversed_at::date) > p_as_of))
  ), 0);
  IF v_open < 0 THEN
    RETURN 0;
  END IF;
  RETURN v_open;
END;
$$;

CREATE OR REPLACE FUNCTION public.ap_payment_carrying_myr(p_payment_id uuid, p_as_of date)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_payment public.supplier_payments%ROWTYPE;
  v_allocated numeric(20,4);
BEGIN
  SELECT * INTO v_payment FROM public.supplier_payments WHERE id = p_payment_id;
  IF NOT FOUND OR v_payment.payment_date > p_as_of THEN RETURN 0; END IF;
  IF v_payment.status = 'reversed' AND COALESCE(v_payment.reversed_on, v_payment.payment_date) <= p_as_of THEN
    RETURN 0;
  END IF;
  IF v_payment.status NOT IN ('posted', 'reversed') THEN RETURN 0; END IF;
  SELECT COALESCE(sum(public.ap_advance_credit(a.journal_id)), 0) INTO v_allocated
  FROM public.supplier_payment_allocations a
  WHERE a.payment_id = p_payment_id
    AND COALESCE(a.allocated_on, v_payment.payment_date) <= p_as_of
    AND (a.status = 'posted' OR (a.status = 'unallocated' AND a.unallocated_at::date > p_as_of));
  RETURN public.ap_payment_recognition_myr(p_payment_id) - v_allocated;
END;
$$;

CREATE OR REPLACE FUNCTION public.ap_credit_unallocated_myr(p_credit_id uuid, p_as_of date)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_note public.supplier_adjustments%ROWTYPE;
  v_allocated numeric(20,4);
BEGIN
  SELECT * INTO v_note FROM public.supplier_adjustments WHERE id = p_credit_id;
  IF NOT FOUND OR v_note.adjustment_type <> 'supplier_credit_note' OR v_note.bill_id IS NOT NULL THEN
    RETURN 0;
  END IF;
  IF v_note.adjustment_date > p_as_of THEN RETURN 0; END IF;
  IF v_note.status = 'reversed' AND COALESCE(v_note.reversed_on, v_note.reversed_at::date, v_note.adjustment_date) <= p_as_of THEN
    RETURN 0;
  END IF;
  IF v_note.status NOT IN ('posted', 'reversed') THEN RETURN 0; END IF;
  SELECT COALESCE(sum(public.ap_credit_allocation_myr(c.id)), 0) INTO v_allocated
  FROM public.supplier_credit_allocations c
  WHERE c.credit_note_id = p_credit_id
    AND c.allocated_on <= p_as_of
    AND (c.status = 'posted' OR (v_note.status = 'reversed' AND COALESCE(v_note.reversed_on, v_note.reversed_at::date) > p_as_of));
  RETURN public.ap_adjustment_recognition_myr(p_credit_id) - v_allocated;
END;
$$;

CREATE OR REPLACE FUNCTION public.supplier_statement(
  p_company_id uuid,
  p_supplier_id uuid,
  p_from date,
  p_to date,
  p_as_of date DEFAULT NULL
)
RETURNS TABLE (
  entry_date date,
  document_type text,
  document_number text,
  description text,
  currency text,
  exchange_rate numeric,
  original_amount numeric,
  recognition_myr numeric,
  outstanding_amount numeric,
  outstanding_myr numeric,
  debit numeric,
  credit numeric,
  balance numeric,
  functional_debit numeric,
  functional_credit numeric,
  functional_balance numeric,
  allocation_reference text,
  journal_id uuid
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_as_of date := COALESCE(p_as_of, p_to);
BEGIN
  PERFORM public.require_permission(p_company_id, 'ap.report.read');
  PERFORM public.ap_supplier_in_company(p_company_id, p_supplier_id);
  IF p_from > p_to THEN
    RAISE EXCEPTION 'statement start date must not be after the end date';
  END IF;

  RETURN QUERY
  WITH movements AS (
    SELECT b.supplier_invoice_date AS entry_date,
           'bill'::text AS document_type,
           COALESCE(b.bill_number, b.supplier_invoice_number) AS document_number,
           COALESCE(b.notes, 'Supplier bill') AS description,
           b.currency,
           b.exchange_rate,
           b.total AS original_amount,
           public.ap_bill_recognition_myr(b.id) AS recognition_myr,
           public.ap_bill_open_as_of(b.id, v_as_of) AS outstanding_amount,
           public.ap_bill_carrying_myr(b.id, v_as_of) AS outstanding_myr,
           0::numeric(20,4) AS debit,
           b.total AS credit,
           0::numeric(20,4) AS functional_debit,
           public.ap_bill_recognition_myr(b.id) AS functional_credit,
           NULL::text AS allocation_reference,
           b.journal_id,
           1 AS sort_key
    FROM public.supplier_bills b
    WHERE b.company_id = p_company_id AND b.supplier_id = p_supplier_id
      AND b.supplier_invoice_date BETWEEN p_from AND p_to
      AND b.supplier_invoice_date <= v_as_of
      AND (
        b.status IN ('posted', 'partially_paid', 'paid', 'overdue')
        OR (b.status = 'reversed' AND COALESCE(b.reversed_on, b.reversed_at::date, b.supplier_invoice_date) > v_as_of)
      )
    UNION ALL
    SELECT a.adjustment_date,
           a.adjustment_type,
           COALESCE(a.adjustment_number, a.id::text),
           CASE WHEN a.bill_id IS NULL THEN a.adjustment_type ELSE a.adjustment_type || ' included in linked bill' END,
           a.currency,
           a.exchange_rate,
           a.total,
           public.ap_adjustment_recognition_myr(a.id),
           CASE
             WHEN a.adjustment_type = 'supplier_credit_note' AND a.bill_id IS NULL THEN
               GREATEST(a.total - COALESCE((
                 SELECT sum(c.amount) FROM public.supplier_credit_allocations c
                 WHERE c.credit_note_id = a.id AND c.allocated_on <= v_as_of AND c.status = 'posted'
               ), 0), 0)
             WHEN a.adjustment_type = 'supplier_debit_note' AND a.bill_id IS NULL THEN a.total
             ELSE 0
           END,
           CASE
             WHEN a.adjustment_type = 'supplier_credit_note' AND a.bill_id IS NULL THEN public.ap_credit_unallocated_myr(a.id, v_as_of)
             WHEN a.adjustment_type = 'supplier_debit_note' AND a.bill_id IS NULL THEN public.ap_adjustment_recognition_myr(a.id)
             ELSE 0
           END,
           CASE WHEN a.adjustment_type = 'supplier_credit_note' THEN a.total ELSE 0 END,
           CASE WHEN a.adjustment_type = 'supplier_debit_note' THEN a.total ELSE 0 END,
           CASE WHEN a.adjustment_type = 'supplier_credit_note' THEN public.ap_adjustment_recognition_myr(a.id) ELSE 0 END,
           CASE WHEN a.adjustment_type = 'supplier_debit_note' THEN public.ap_adjustment_recognition_myr(a.id) ELSE 0 END,
           CASE WHEN a.bill_id IS NULL THEN NULL ELSE a.bill_id::text END,
           a.journal_id,
           2
    FROM public.supplier_adjustments a
    WHERE a.company_id = p_company_id AND a.supplier_id = p_supplier_id
      AND a.adjustment_date BETWEEN p_from AND p_to
      AND a.adjustment_date <= v_as_of
      AND (a.status = 'posted' OR (a.status = 'reversed' AND COALESCE(a.reversed_on, a.reversed_at::date, a.adjustment_date) > v_as_of))
    UNION ALL
    SELECT p.payment_date,
           'payment',
           COALESCE(p.payment_number, p.id::text),
           COALESCE(p.description, 'Supplier payment'),
           p.currency,
           p.exchange_rate,
           p.amount,
           public.ap_payment_recognition_myr(p.id),
           GREATEST(p.amount - COALESCE((
             SELECT sum(a.amount) FROM public.supplier_payment_allocations a
             WHERE a.payment_id = p.id
               AND COALESCE(a.allocated_on, p.payment_date) <= v_as_of
               AND (a.status = 'posted' OR (a.status = 'unallocated' AND a.unallocated_at::date > v_as_of))
           ), 0), 0),
           public.ap_payment_carrying_myr(p.id, v_as_of),
           p.amount,
           0::numeric(20,4),
           public.ap_payment_recognition_myr(p.id),
           0::numeric(20,4),
           (
             SELECT string_agg(COALESCE(b.bill_number, b.supplier_invoice_number), ', ' ORDER BY b.bill_number)
             FROM public.supplier_payment_allocations a
             JOIN public.supplier_bills b ON b.id = a.bill_id
             WHERE a.payment_id = p.id
               AND COALESCE(a.allocated_on, p.payment_date) <= v_as_of
               AND a.status = 'posted'
           ),
           p.journal_id,
           3
    FROM public.supplier_payments p
    WHERE p.company_id = p_company_id AND p.supplier_id = p_supplier_id
      AND p.payment_date BETWEEN p_from AND p_to
      AND p.payment_date <= v_as_of
      AND (p.status = 'posted' OR (p.status = 'reversed' AND COALESCE(p.reversed_on, p.payment_date) > v_as_of))
    UNION ALL
    SELECT COALESCE(a.allocated_on, p.payment_date),
           'payment_allocation',
           COALESCE(p.payment_number, p.id::text),
           'Payment allocation',
           p.currency,
           p.exchange_rate,
           a.amount,
           public.ap_allocation_payable_myr(a.id),
           0::numeric(20,4),
           0::numeric(20,4),
           0::numeric(20,4),
           0::numeric(20,4),
           0::numeric(20,4),
           0::numeric(20,4),
           COALESCE(b.bill_number, b.supplier_invoice_number),
           a.journal_id,
           4
    FROM public.supplier_payment_allocations a
    JOIN public.supplier_payments p ON p.id = a.payment_id
    JOIN public.supplier_bills b ON b.id = a.bill_id
    WHERE a.company_id = p_company_id AND p.supplier_id = p_supplier_id
      AND COALESCE(a.allocated_on, p.payment_date) BETWEEN p_from AND p_to
      AND COALESCE(a.allocated_on, p.payment_date) <= v_as_of
      AND (a.status = 'posted' OR (a.status = 'unallocated' AND a.unallocated_at::date > v_as_of))
    UNION ALL
    SELECT c.allocated_on,
           'credit_allocation',
           COALESCE(n.adjustment_number, n.id::text),
           'Credit allocation',
           n.currency,
           n.exchange_rate,
           c.amount,
           public.ap_credit_allocation_myr(c.id),
           0::numeric(20,4),
           0::numeric(20,4),
           0::numeric(20,4),
           0::numeric(20,4),
           0::numeric(20,4),
           0::numeric(20,4),
           COALESCE(b.bill_number, b.supplier_invoice_number),
           n.journal_id,
           5
    FROM public.supplier_credit_allocations c
    JOIN public.supplier_adjustments n ON n.id = c.credit_note_id
    JOIN public.supplier_bills b ON b.id = c.bill_id
    WHERE c.company_id = p_company_id AND n.supplier_id = p_supplier_id
      AND c.allocated_on BETWEEN p_from AND p_to
      AND c.allocated_on <= v_as_of
      AND c.status = 'posted'
  )
  SELECT m.entry_date, m.document_type, m.document_number, m.description, m.currency, m.exchange_rate,
         m.original_amount, m.recognition_myr, m.outstanding_amount, m.outstanding_myr,
         m.debit, m.credit,
         sum(m.credit - m.debit) OVER (PARTITION BY m.currency ORDER BY m.entry_date, m.sort_key, m.document_number),
         m.functional_debit, m.functional_credit,
         sum(m.functional_credit - m.functional_debit) OVER (ORDER BY m.entry_date, m.sort_key, m.document_number),
         m.allocation_reference, m.journal_id
  FROM movements m
  ORDER BY m.entry_date, m.sort_key, m.document_number;
END;
$$;


CREATE OR REPLACE FUNCTION public.ap_bill_carrying_myr(p_bill_id uuid, p_as_of date)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_bill public.supplier_bills%ROWTYPE;
  v_carrying numeric(20,4);
BEGIN
  SELECT * INTO v_bill FROM public.supplier_bills WHERE id = p_bill_id;
  IF NOT FOUND OR public.ap_bill_open_as_of(p_bill_id, p_as_of) <= 0 THEN
    RETURN 0;
  END IF;
  v_carrying := public.ap_bill_recognition_myr(p_bill_id);
  v_carrying := v_carrying + COALESCE((
    SELECT sum(public.ap_adjustment_recognition_myr(a.id))
    FROM public.supplier_adjustments a
    WHERE a.bill_id = p_bill_id
      AND a.adjustment_type = 'supplier_debit_note'
      AND a.adjustment_date <= p_as_of
      AND (a.status = 'posted' OR (a.status = 'reversed' AND COALESCE(a.reversed_on, a.reversed_at::date) > p_as_of))
  ), 0);
  v_carrying := v_carrying - COALESCE((
    SELECT sum(public.ap_allocation_payable_myr(a.id))
    FROM public.supplier_payment_allocations a
    JOIN public.supplier_payments p ON p.id = a.payment_id
    WHERE a.bill_id = p_bill_id
      AND COALESCE(a.allocated_on, p.payment_date) <= p_as_of
      AND (a.status = 'posted' OR (a.status = 'unallocated' AND a.unallocated_at::date > p_as_of))
  ), 0);
  v_carrying := v_carrying - COALESCE((
    SELECT sum(public.ap_credit_allocation_myr(c.id))
    FROM public.supplier_credit_allocations c
    JOIN public.supplier_adjustments n ON n.id = c.credit_note_id
    WHERE c.bill_id = p_bill_id
      AND c.allocated_on <= p_as_of
      AND (c.status = 'posted' OR (n.status = 'reversed' AND COALESCE(n.reversed_on, n.reversed_at::date) > p_as_of))
  ), 0);
  RETURN v_carrying;
END;
$$;

CREATE OR REPLACE FUNCTION public.ap_aging(
  p_company_id uuid,
  p_as_of date
)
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
    SELECT b.supplier_id, b.due_date, public.ap_bill_carrying_myr(b.id, p_as_of) AS carrying
    FROM public.supplier_bills b
    WHERE b.company_id = p_company_id AND b.supplier_invoice_date <= p_as_of
  ),
  debit_items AS (
    SELECT a.supplier_id, a.adjustment_date AS due_date, public.ap_adjustment_recognition_myr(a.id) AS carrying
    FROM public.supplier_adjustments a
    WHERE a.company_id = p_company_id
      AND a.adjustment_type = 'supplier_debit_note'
      AND a.bill_id IS NULL
      AND a.adjustment_date <= p_as_of
      AND (a.status = 'posted' OR (a.status = 'reversed' AND COALESCE(a.reversed_on, a.reversed_at::date) > p_as_of))
  ),
  open_items AS (
    SELECT * FROM bill_items WHERE carrying <> 0
    UNION ALL
    SELECT * FROM debit_items WHERE carrying <> 0
  ),
  credits AS (
    SELECT a.supplier_id, COALESCE(sum(public.ap_credit_unallocated_myr(a.id, p_as_of)), 0) AS unallocated_myr
    FROM public.supplier_adjustments a
    WHERE a.company_id = p_company_id
      AND a.adjustment_type = 'supplier_credit_note'
      AND a.bill_id IS NULL
    GROUP BY a.supplier_id
  ),
  allocated AS (
    SELECT n.supplier_id, COALESCE(sum(public.ap_credit_allocation_myr(c.id)), 0) AS allocated_myr
    FROM public.supplier_credit_allocations c
    JOIN public.supplier_adjustments n ON n.id = c.credit_note_id
    WHERE c.company_id = p_company_id
      AND c.allocated_on <= p_as_of
      AND (c.status = 'posted' OR (n.status = 'reversed' AND COALESCE(n.reversed_on, n.reversed_at::date) > p_as_of))
    GROUP BY n.supplier_id
  )
  SELECT s.id, s.supplier_code,
    COALESCE(sum(CASE WHEN p_as_of <= i.due_date THEN i.carrying ELSE 0 END), 0),
    COALESCE(sum(CASE WHEN p_as_of - i.due_date BETWEEN 1 AND 30 THEN i.carrying ELSE 0 END), 0),
    COALESCE(sum(CASE WHEN p_as_of - i.due_date BETWEEN 31 AND 60 THEN i.carrying ELSE 0 END), 0),
    COALESCE(sum(CASE WHEN p_as_of - i.due_date BETWEEN 61 AND 90 THEN i.carrying ELSE 0 END), 0),
    COALESCE(sum(CASE WHEN p_as_of - i.due_date > 90 THEN i.carrying ELSE 0 END), 0),
    COALESCE(sum(i.carrying), 0) - COALESCE(max(cr.unallocated_myr), 0),
    COALESCE(sum(i.carrying), 0) - COALESCE(max(cr.unallocated_myr), 0),
    COALESCE((
      SELECT sum(public.ap_payment_carrying_myr(p.id, p_as_of))
      FROM public.supplier_payments p
      WHERE p.company_id = p_company_id AND p.supplier_id = s.id
    ), 0),
    COALESCE(sum(i.carrying), 0),
    COALESCE(max(cr.unallocated_myr), 0),
    COALESCE(max(al.allocated_myr), 0),
    COALESCE(sum(i.carrying), 0) - COALESCE(max(cr.unallocated_myr), 0)
  FROM public.suppliers s
  LEFT JOIN open_items i ON i.supplier_id = s.id
  LEFT JOIN credits cr ON cr.supplier_id = s.id
  LEFT JOIN allocated al ON al.supplier_id = s.id
  WHERE s.company_id = p_company_id
  GROUP BY s.id, s.supplier_code;
END;
$$;

CREATE OR REPLACE FUNCTION public.ap_aging_detail(p_company_id uuid, p_as_of date)
RETURNS TABLE (
  supplier_id uuid,
  supplier_code text,
  document_reference text,
  document_date date,
  due_date date,
  currency text,
  original_amount numeric,
  outstanding_amount numeric,
  exchange_rate numeric,
  outstanding_myr numeric,
  days_overdue integer,
  aging_bucket text
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  PERFORM public.require_permission(p_company_id, 'ap.report.read');
  RETURN QUERY
  SELECT b.supplier_id, s.supplier_code,
         COALESCE(b.bill_number, b.supplier_invoice_number),
         b.supplier_invoice_date, b.due_date, b.currency, b.total,
         public.ap_bill_open_as_of(b.id, p_as_of),
         b.exchange_rate,
         public.ap_bill_carrying_myr(b.id, p_as_of),
         GREATEST(p_as_of - b.due_date, 0),
         CASE
           WHEN p_as_of <= b.due_date THEN 'current'
           WHEN p_as_of - b.due_date BETWEEN 1 AND 30 THEN '1_30'
           WHEN p_as_of - b.due_date BETWEEN 31 AND 60 THEN '31_60'
           WHEN p_as_of - b.due_date BETWEEN 61 AND 90 THEN '61_90'
           ELSE 'over_90'
         END
  FROM public.supplier_bills b
  JOIN public.suppliers s ON s.id = b.supplier_id
  WHERE b.company_id = p_company_id
    AND public.ap_bill_open_as_of(b.id, p_as_of) > 0
  UNION ALL
  SELECT a.supplier_id, s.supplier_code,
         COALESCE(a.adjustment_number, a.id::text),
         a.adjustment_date, a.adjustment_date, a.currency, a.total, a.total, a.exchange_rate,
         public.ap_adjustment_recognition_myr(a.id),
         GREATEST(p_as_of - a.adjustment_date, 0),
         CASE
           WHEN p_as_of <= a.adjustment_date THEN 'current'
           WHEN p_as_of - a.adjustment_date BETWEEN 1 AND 30 THEN '1_30'
           WHEN p_as_of - a.adjustment_date BETWEEN 31 AND 60 THEN '31_60'
           WHEN p_as_of - a.adjustment_date BETWEEN 61 AND 90 THEN '61_90'
           ELSE 'over_90'
         END
  FROM public.supplier_adjustments a
  JOIN public.suppliers s ON s.id = a.supplier_id
  WHERE a.company_id = p_company_id
    AND a.adjustment_type = 'supplier_debit_note'
    AND a.bill_id IS NULL
    AND a.adjustment_date <= p_as_of
    AND (a.status = 'posted' OR (a.status = 'reversed' AND COALESCE(a.reversed_on, a.reversed_at::date) > p_as_of))
  ORDER BY 2, 4, 3;
END;
$$;

CREATE OR REPLACE FUNCTION public.ap_reconciliation(p_company_id uuid, p_as_of date)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_gross numeric(20,4);
  v_debits numeric(20,4);
  v_allocated numeric(20,4);
  v_unallocated_credits numeric(20,4);
  v_advances numeric(20,4);
  v_net numeric(20,4);
  v_control numeric(20,4);
  v_difference numeric(20,4);
BEGIN
  PERFORM public.require_permission(p_company_id, 'ap.report.read');
  SELECT COALESCE(sum(public.ap_bill_carrying_myr(b.id, p_as_of)), 0) INTO v_gross
  FROM public.supplier_bills b
  WHERE b.company_id = p_company_id;
  SELECT COALESCE(sum(public.ap_adjustment_recognition_myr(a.id)), 0) INTO v_debits
  FROM public.supplier_adjustments a
  WHERE a.company_id = p_company_id
    AND a.adjustment_type = 'supplier_debit_note'
    AND a.bill_id IS NULL
    AND a.adjustment_date <= p_as_of
    AND (a.status = 'posted' OR (a.status = 'reversed' AND COALESCE(a.reversed_on, a.reversed_at::date) > p_as_of));
  SELECT COALESCE(sum(public.ap_credit_allocation_myr(c.id)), 0) INTO v_allocated
  FROM public.supplier_credit_allocations c
  JOIN public.supplier_adjustments n ON n.id = c.credit_note_id
  WHERE c.company_id = p_company_id
    AND c.allocated_on <= p_as_of
    AND (c.status = 'posted' OR (n.status = 'reversed' AND COALESCE(n.reversed_on, n.reversed_at::date) > p_as_of));
  SELECT COALESCE(sum(public.ap_credit_unallocated_myr(a.id, p_as_of)), 0) INTO v_unallocated_credits
  FROM public.supplier_adjustments a
  WHERE a.company_id = p_company_id;
  SELECT COALESCE(sum(public.ap_payment_carrying_myr(p.id, p_as_of)), 0) INTO v_advances
  FROM public.supplier_payments p
  WHERE p.company_id = p_company_id;
  v_net := v_gross + v_debits - v_unallocated_credits;
  v_control := public.ap_control_balance(p_company_id, p_as_of);
  v_difference := v_net - v_control;
  RETURN jsonb_build_object(
    'as_of', p_as_of,
    'currency', 'MYR',
    'gross_outstanding_bills', v_gross,
    'unlinked_debit_notes', v_debits,
    'allocated_supplier_credits', v_allocated,
    'unallocated_supplier_credits', v_unallocated_credits,
    'unallocated_supplier_advances', v_advances,
    'net_ap_exposure', v_net,
    'ap_control_balance', v_control,
    'reconciliation_difference', v_difference,
    'reconciliation_status', CASE WHEN v_difference = 0 THEN 'reconciled' ELSE 'failed' END,
    'error_code', CASE WHEN v_difference = 0 THEN NULL ELSE 'AP_CONTROL_MISMATCH' END
  );
END;
$$;

REVOKE ALL ON FUNCTION public.ap_reverse_posted_journal(uuid, text, text, date) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ap_bill_open_as_of(uuid, date) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ap_bill_carrying_myr(uuid, date) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ap_payment_carrying_myr(uuid, date) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ap_credit_unallocated_myr(uuid, date) FROM PUBLIC, authenticated, anon;

GRANT EXECUTE ON FUNCTION public.unallocate_supplier_payment(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reverse_supplier_payment(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reverse_supplier_bill_result(uuid, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reverse_supplier_adjustment_result(uuid, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reverse_supplier_opening_balances_result(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.supplier_statement(uuid, uuid, date, date, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ap_aging(uuid, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ap_aging_detail(uuid, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ap_reconciliation(uuid, date) TO authenticated;

INSERT INTO public.schema_migrations (version)
VALUES ('202612230022_phase3_1_ap_hardening')
ON CONFLICT (version) DO NOTHING;
