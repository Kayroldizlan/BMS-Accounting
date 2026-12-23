-- Phase 3 AP multi-currency statement, aging, and reconciliation.
-- Migrations 202612230001 through 202612230020 are not modified.
-- Outstanding MYR carrying amounts come from posted journal lines, not from
-- revaluing the remaining foreign-currency balance at the original rate.

CREATE OR REPLACE FUNCTION public.ap_payable_credit(p_journal_id uuid)
RETURNS numeric
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT COALESCE(sum(jl.credit), 0)::numeric(20,4)
  FROM public.journal_lines jl
  JOIN public.ap_settings s ON s.payable_account_id = jl.account_id AND s.company_id = jl.company_id
  WHERE jl.journal_id = p_journal_id;
$$;

CREATE OR REPLACE FUNCTION public.ap_payable_debit(p_journal_id uuid)
RETURNS numeric
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT COALESCE(sum(jl.debit), 0)::numeric(20,4)
  FROM public.journal_lines jl
  JOIN public.ap_settings s ON s.payable_account_id = jl.account_id AND s.company_id = jl.company_id
  WHERE jl.journal_id = p_journal_id;
$$;

CREATE OR REPLACE FUNCTION public.ap_advance_credit(p_journal_id uuid)
RETURNS numeric
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT COALESCE(sum(jl.credit), 0)::numeric(20,4)
  FROM public.journal_lines jl
  JOIN public.ap_settings s ON s.advances_account_id = jl.account_id AND s.company_id = jl.company_id
  WHERE jl.journal_id = p_journal_id;
$$;

CREATE OR REPLACE FUNCTION public.ap_bill_recognition_myr(p_bill_id uuid)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_bill public.supplier_bills%ROWTYPE;
  v_amount numeric(20,4);
BEGIN
  SELECT * INTO v_bill FROM public.supplier_bills WHERE id = p_bill_id;
  IF NOT FOUND THEN RETURN 0; END IF;
  IF v_bill.is_opening THEN
    RETURN COALESCE(v_bill.functional_total, round(v_bill.total * v_bill.exchange_rate, 4));
  END IF;
  IF v_bill.journal_id IS NULL THEN
    RETURN COALESCE(v_bill.functional_total, round(v_bill.total * v_bill.exchange_rate, 4));
  END IF;
  v_amount := public.ap_payable_credit(v_bill.journal_id);
  IF v_amount = 0 THEN
    RETURN COALESCE(v_bill.functional_total, round(v_bill.total * v_bill.exchange_rate, 4));
  END IF;
  RETURN v_amount;
END;
$$;

CREATE OR REPLACE FUNCTION public.ap_adjustment_recognition_myr(p_adjustment_id uuid)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_note public.supplier_adjustments%ROWTYPE;
  v_amount numeric(20,4);
BEGIN
  SELECT * INTO v_note FROM public.supplier_adjustments WHERE id = p_adjustment_id;
  IF NOT FOUND OR v_note.journal_id IS NULL THEN
    RETURN round(COALESCE(v_note.total, 0) * COALESCE(v_note.exchange_rate, 1), 4);
  END IF;
  IF v_note.adjustment_type = 'supplier_credit_note' THEN
    v_amount := public.ap_payable_debit(v_note.journal_id);
  ELSE
    v_amount := public.ap_payable_credit(v_note.journal_id);
  END IF;
  IF v_amount = 0 THEN
    RETURN round(v_note.total * v_note.exchange_rate, 4);
  END IF;
  RETURN v_amount;
END;
$$;

CREATE OR REPLACE FUNCTION public.ap_allocation_payable_myr(p_allocation_id uuid)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_alloc public.supplier_payment_allocations%ROWTYPE;
  v_bill public.supplier_bills%ROWTYPE;
  v_amount numeric(20,4);
BEGIN
  SELECT * INTO v_alloc FROM public.supplier_payment_allocations WHERE id = p_allocation_id;
  IF NOT FOUND THEN RETURN 0; END IF;
  IF v_alloc.journal_id IS NOT NULL THEN
    v_amount := public.ap_payable_debit(v_alloc.journal_id);
    IF v_amount > 0 THEN RETURN v_amount; END IF;
  END IF;
  SELECT * INTO v_bill FROM public.supplier_bills WHERE id = v_alloc.bill_id;
  RETURN round(v_alloc.amount * COALESCE(v_bill.exchange_rate, 1), 4);
END;
$$;

CREATE OR REPLACE FUNCTION public.ap_credit_allocation_myr(p_allocation_id uuid)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_alloc public.supplier_credit_allocations%ROWTYPE;
  v_note public.supplier_adjustments%ROWTYPE;
  v_recognition numeric(20,4);
  v_prior numeric(20,4);
BEGIN
  SELECT * INTO v_alloc FROM public.supplier_credit_allocations WHERE id = p_allocation_id;
  IF NOT FOUND THEN RETURN 0; END IF;
  SELECT * INTO v_note FROM public.supplier_adjustments WHERE id = v_alloc.credit_note_id;
  v_recognition := public.ap_adjustment_recognition_myr(v_note.id);
  SELECT COALESCE(sum(c.amount), 0) INTO v_prior
  FROM public.supplier_credit_allocations c
  WHERE c.credit_note_id = v_note.id
    AND c.id <> v_alloc.id
    AND c.status = 'posted'
    AND (c.allocated_on < v_alloc.allocated_on OR (c.allocated_on = v_alloc.allocated_on AND c.created_at < v_alloc.created_at));
  IF v_prior + v_alloc.amount = v_note.total THEN
    RETURN v_recognition - round(v_recognition * v_prior / v_note.total, 4);
  END IF;
  RETURN round(v_recognition * v_alloc.amount / v_note.total, 4);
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
      AND (a.status = 'posted' OR (a.status = 'reversed' AND a.reversed_at::date > p_as_of))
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
      AND (c.status = 'posted' OR (n.status = 'reversed' AND n.reversed_at::date > p_as_of))
  ), 0);
  RETURN v_carrying;
END;
$$;

CREATE OR REPLACE FUNCTION public.ap_payment_recognition_myr(p_payment_id uuid)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_payment public.supplier_payments%ROWTYPE;
BEGIN
  SELECT * INTO v_payment FROM public.supplier_payments WHERE id = p_payment_id;
  IF NOT FOUND THEN RETURN 0; END IF;
  IF v_payment.functional_amount <> 0 THEN RETURN v_payment.functional_amount; END IF;
  RETURN round(v_payment.amount * v_payment.exchange_rate, 4);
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
  IF v_payment.status = 'reversed' THEN RETURN 0; END IF;
  IF v_payment.status <> 'posted' THEN RETURN 0; END IF;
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
  IF v_note.status = 'reversed' AND COALESCE(v_note.reversed_at::date, v_note.adjustment_date) <= p_as_of THEN
    RETURN 0;
  END IF;
  IF v_note.status NOT IN ('posted', 'reversed') THEN RETURN 0; END IF;
  SELECT COALESCE(sum(public.ap_credit_allocation_myr(c.id)), 0) INTO v_allocated
  FROM public.supplier_credit_allocations c
  WHERE c.credit_note_id = p_credit_id
    AND c.allocated_on <= p_as_of
    AND c.status = 'posted';
  RETURN public.ap_adjustment_recognition_myr(p_credit_id) - v_allocated;
END;
$$;

DROP FUNCTION IF EXISTS public.supplier_statement(uuid, uuid, date, date);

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
        OR (b.status = 'reversed' AND COALESCE(b.reversed_at::date, b.supplier_invoice_date) > v_as_of)
      )
    UNION ALL
    SELECT a.adjustment_date,
           a.adjustment_type,
           COALESCE(a.adjustment_number, a.id::text),
           a.adjustment_type,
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
      AND (a.status = 'posted' OR (a.status = 'reversed' AND COALESCE(a.reversed_at::date, a.adjustment_date) > v_as_of))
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
      AND p.status = 'posted'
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
      AND a.status = 'posted'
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

CREATE OR REPLACE FUNCTION public.supplier_statement_summary(
  p_company_id uuid,
  p_supplier_id uuid,
  p_from date,
  p_to date,
  p_as_of date DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_as_of date := COALESCE(p_as_of, p_to);
  v_currencies jsonb;
  v_functional jsonb;
BEGIN
  PERFORM public.require_permission(p_company_id, 'ap.report.read');
  PERFORM public.ap_supplier_in_company(p_company_id, p_supplier_id);

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'currency', c.currency,
    'opening_balance', c.opening_balance,
    'debit_total', c.debit_total,
    'credit_total', c.credit_total,
    'closing_balance', c.opening_balance + c.credit_total - c.debit_total
  ) ORDER BY c.currency), '[]'::jsonb)
  INTO v_currencies
  FROM (
    SELECT s.currency,
           COALESCE(sum(s.credit - s.debit) FILTER (WHERE s.entry_date < p_from), 0) AS opening_balance,
           COALESCE(sum(s.debit) FILTER (WHERE s.entry_date BETWEEN p_from AND p_to), 0) AS debit_total,
           COALESCE(sum(s.credit) FILTER (WHERE s.entry_date BETWEEN p_from AND p_to), 0) AS credit_total
    FROM public.supplier_statement(p_company_id, p_supplier_id, DATE '1900-01-01', v_as_of, v_as_of) s
    GROUP BY s.currency
  ) c;

  SELECT jsonb_build_object(
    'currency', 'MYR',
    'opening_balance', COALESCE(sum(s.functional_credit - s.functional_debit) FILTER (WHERE s.entry_date < p_from), 0),
    'debit_total', COALESCE(sum(s.functional_debit) FILTER (WHERE s.entry_date BETWEEN p_from AND p_to), 0),
    'credit_total', COALESCE(sum(s.functional_credit) FILTER (WHERE s.entry_date BETWEEN p_from AND p_to), 0),
    'closing_balance', COALESCE(sum(s.functional_credit - s.functional_debit) FILTER (WHERE s.entry_date <= p_to), 0)
  )
  INTO v_functional
  FROM public.supplier_statement(p_company_id, p_supplier_id, DATE '1900-01-01', v_as_of, v_as_of) s;

  RETURN jsonb_build_object(
    'statement_start', p_from,
    'statement_end', p_to,
    'as_of', v_as_of,
    'balances_by_currency', v_currencies,
    'functional_summary', v_functional
  );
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
      AND (a.status = 'posted' OR (a.status = 'reversed' AND a.reversed_at::date > p_as_of))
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
    WHERE c.company_id = p_company_id AND c.allocated_on <= p_as_of AND c.status = 'posted'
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
    AND a.status = 'posted'
    AND a.outstanding_amount > 0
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
    AND (a.status = 'posted' OR (a.status = 'reversed' AND a.reversed_at::date > p_as_of));
  SELECT COALESCE(sum(public.ap_credit_allocation_myr(c.id)), 0) INTO v_allocated
  FROM public.supplier_credit_allocations c
  WHERE c.company_id = p_company_id AND c.allocated_on <= p_as_of AND c.status = 'posted';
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

REVOKE ALL ON FUNCTION public.ap_payable_credit(uuid) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ap_payable_debit(uuid) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ap_advance_credit(uuid) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ap_bill_recognition_myr(uuid) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ap_adjustment_recognition_myr(uuid) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ap_allocation_payable_myr(uuid) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ap_credit_allocation_myr(uuid) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ap_bill_carrying_myr(uuid, date) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ap_payment_recognition_myr(uuid) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ap_payment_carrying_myr(uuid, date) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ap_credit_unallocated_myr(uuid, date) FROM PUBLIC, authenticated, anon;

REVOKE ALL ON FUNCTION public.supplier_statement(uuid, uuid, date, date, date) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.supplier_statement_summary(uuid, uuid, date, date, date) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.ap_aging(uuid, date) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.ap_aging_detail(uuid, date) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.ap_reconciliation(uuid, date) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.supplier_statement(uuid, uuid, date, date, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.supplier_statement_summary(uuid, uuid, date, date, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ap_aging(uuid, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ap_aging_detail(uuid, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ap_reconciliation(uuid, date) TO authenticated;

INSERT INTO public.schema_migrations (version)
VALUES ('202612230021_phase3_ap_reporting')
ON CONFLICT (version) DO NOTHING;
