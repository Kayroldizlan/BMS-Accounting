-- Phase 1 posting, period control, opening balances, general ledger, and trial balance.
-- Functions are SECURITY DEFINER and re-check authentication, membership, and permission.

CREATE OR REPLACE FUNCTION public.next_document_number(p_company_id uuid, p_sequence_key text, p_prefix text)
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_number bigint;
BEGIN
  INSERT INTO public.document_sequences (company_id, sequence_key, next_value)
  VALUES (p_company_id, p_sequence_key, 2)
  ON CONFLICT (company_id, sequence_key)
  DO UPDATE SET next_value = public.document_sequences.next_value + 1
  RETURNING next_value - 1 INTO v_number;

  RETURN p_prefix || lpad(v_number::text, 6, '0');
END;
$$;

CREATE OR REPLACE FUNCTION public.require_permission(p_company_id uuid, p_permission text)
RETURNS void
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'authentication required';
  END IF;
  IF NOT public.has_permission(p_company_id, p_permission) THEN
    RAISE EXCEPTION 'permission denied: %', p_permission;
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_fiscal_year(p_company_id uuid, p_start_year integer)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_year_id uuid;
  v_start date := make_date(p_start_year, 4, 1);
  v_month date;
  v_period integer;
BEGIN
  PERFORM public.require_permission(p_company_id, 'period.lock');

  INSERT INTO public.fiscal_years (company_id, label, starts_on, ends_on)
  VALUES (
    p_company_id,
    p_start_year::text || '/' || (p_start_year + 1)::text,
    v_start,
    (v_start + INTERVAL '1 year' - INTERVAL '1 day')::date
  )
  RETURNING id INTO v_year_id;

  FOR v_period IN 1..12 LOOP
    v_month := (v_start + ((v_period - 1) || ' months')::interval)::date;
    INSERT INTO public.fiscal_periods (
      company_id, fiscal_year_id, period_number, starts_on, ends_on
    ) VALUES (
      p_company_id,
      v_year_id,
      v_period,
      v_month,
      (v_month + INTERVAL '1 month' - INTERVAL '1 day')::date
    );
  END LOOP;

  PERFORM public.write_audit(
    p_company_id, 'fiscal_year.created', 'fiscal_year', v_year_id::text, NULL,
    jsonb_build_object('start_year', p_start_year)
  );
  RETURN v_year_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.lock_fiscal_period(p_period_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_period public.fiscal_periods%ROWTYPE;
BEGIN
  SELECT * INTO v_period FROM public.fiscal_periods WHERE id = p_period_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'fiscal period not found'; END IF;
  PERFORM public.require_permission(v_period.company_id, 'period.lock');
  IF v_period.status <> 'open' THEN
    RAISE EXCEPTION 'only an open period can be locked';
  END IF;
  UPDATE public.fiscal_periods
  SET status = 'locked', locked_at = now(), locked_by = auth.uid()
  WHERE id = p_period_id;
  PERFORM public.write_audit(
    v_period.company_id, 'period.locked', 'fiscal_period', p_period_id::text, NULL, NULL
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.unlock_fiscal_period(p_period_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_period public.fiscal_periods%ROWTYPE;
BEGIN
  SELECT * INTO v_period FROM public.fiscal_periods WHERE id = p_period_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'fiscal period not found'; END IF;
  PERFORM public.require_permission(v_period.company_id, 'period.lock');
  IF v_period.status <> 'locked' THEN
    RAISE EXCEPTION 'only a locked period can be unlocked';
  END IF;
  UPDATE public.fiscal_periods
  SET status = 'open', locked_at = NULL, locked_by = NULL
  WHERE id = p_period_id;
  PERFORM public.write_audit(
    v_period.company_id, 'period.unlocked', 'fiscal_period', p_period_id::text, NULL, NULL
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.assert_journal_ready(p_journal_id uuid)
RETURNS public.journal_entries
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_journal public.journal_entries%ROWTYPE;
  v_period public.fiscal_periods%ROWTYPE;
  v_line_count integer;
  v_debit numeric(20,4);
  v_credit numeric(20,4);
BEGIN
  SELECT * INTO v_journal FROM public.journal_entries WHERE id = p_journal_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'journal not found'; END IF;

  SELECT count(*), COALESCE(sum(debit), 0), COALESCE(sum(credit), 0)
    INTO v_line_count, v_debit, v_credit
  FROM public.journal_lines
  WHERE journal_id = p_journal_id;

  IF v_line_count < 2 THEN
    RAISE EXCEPTION 'a journal requires at least two lines';
  END IF;
  IF v_debit <> v_credit THEN
    RAISE EXCEPTION 'journal is unbalanced';
  END IF;
  IF v_debit <= 0 THEN
    RAISE EXCEPTION 'journal total must be greater than zero';
  END IF;

  IF EXISTS (
    SELECT 1
    FROM public.journal_lines jl
    JOIN public.chart_of_accounts a ON a.id = jl.account_id
    WHERE jl.journal_id = p_journal_id
      AND (
        a.company_id <> v_journal.company_id
        OR jl.company_id <> v_journal.company_id
        OR NOT a.is_active
        OR NOT a.is_postable
      )
  ) THEN
    RAISE EXCEPTION 'journal contains an unavailable or incompatible account';
  END IF;

  SELECT * INTO v_period
  FROM public.fiscal_periods
  WHERE company_id = v_journal.company_id
    AND v_journal.journal_date BETWEEN starts_on AND ends_on
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'journal date does not belong to a fiscal period';
  END IF;
  IF v_period.status <> 'open' THEN
    RAISE EXCEPTION 'cannot post into a locked or closed period';
  END IF;
  IF v_journal.fiscal_period_id IS NOT NULL AND v_journal.fiscal_period_id <> v_period.id THEN
    RAISE EXCEPTION 'journal date does not match the assigned fiscal period';
  END IF;

  v_journal.fiscal_period_id := v_period.id;
  v_journal.fiscal_year_id := v_period.fiscal_year_id;
  RETURN v_journal;
END;
$$;

CREATE OR REPLACE FUNCTION public.post_journal(p_journal_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_journal public.journal_entries%ROWTYPE;
  v_ready public.journal_entries%ROWTYPE;
  v_number text;
BEGIN
  SELECT * INTO v_journal FROM public.journal_entries WHERE id = p_journal_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'journal not found'; END IF;
  PERFORM public.require_permission(v_journal.company_id, 'journal.post');

  IF v_journal.status = 'posted' THEN
    RAISE EXCEPTION 'journal is already posted';
  END IF;
  IF v_journal.status <> 'draft' THEN
    RAISE EXCEPTION 'only a draft journal can be posted';
  END IF;

  v_ready := public.assert_journal_ready(p_journal_id);
  v_number := public.next_document_number(v_journal.company_id, 'journal', 'JV-');

  UPDATE public.journal_entries
  SET status = 'posted',
      journal_number = v_number,
      fiscal_period_id = v_ready.fiscal_period_id,
      fiscal_year_id = v_ready.fiscal_year_id,
      posted_by = auth.uid(),
      posted_at = now()
  WHERE id = p_journal_id
    AND status = 'draft';

  IF NOT FOUND THEN
    RAISE EXCEPTION 'journal is already posted';
  END IF;

  PERFORM public.write_audit(
    v_journal.company_id, 'journal.posted', 'journal_entry', p_journal_id::text,
    jsonb_build_object('status', 'draft'),
    jsonb_build_object('status', 'posted', 'journal_number', v_number)
  );
  RETURN p_journal_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.cancel_draft_journal(p_journal_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_journal public.journal_entries%ROWTYPE;
BEGIN
  SELECT * INTO v_journal FROM public.journal_entries WHERE id = p_journal_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'journal not found'; END IF;
  PERFORM public.require_permission(v_journal.company_id, 'journal.draft');
  IF v_journal.status <> 'draft' THEN
    RAISE EXCEPTION 'only a draft journal can be cancelled';
  END IF;
  UPDATE public.journal_entries SET status = 'cancelled' WHERE id = p_journal_id;
  PERFORM public.write_audit(
    v_journal.company_id, 'journal.cancelled', 'journal_entry', p_journal_id::text, NULL, NULL
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.reverse_journal(p_journal_id uuid, p_reversal_date date, p_reason text)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_original public.journal_entries%ROWTYPE;
  v_reversal_id uuid;
BEGIN
  SELECT * INTO v_original FROM public.journal_entries WHERE id = p_journal_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'journal not found'; END IF;
  PERFORM public.require_permission(v_original.company_id, 'journal.reverse');
  IF v_original.status <> 'posted' THEN
    RAISE EXCEPTION 'only a posted journal can be reversed';
  END IF;
  IF p_reason IS NULL OR length(trim(p_reason)) = 0 THEN
    RAISE EXCEPTION 'reversal reason is required';
  END IF;

  INSERT INTO public.journal_entries (
    company_id, branch_id, journal_date, description, source_type, status, reversal_of_id, created_by
  ) VALUES (
    v_original.company_id,
    v_original.branch_id,
    p_reversal_date,
    'Reversal of ' || COALESCE(v_original.journal_number, v_original.id::text),
    'reversal',
    'draft',
    v_original.id,
    auth.uid()
  )
  RETURNING id INTO v_reversal_id;

  INSERT INTO public.journal_lines (
    company_id, journal_id, line_number, account_id, description, debit, credit
  )
  SELECT company_id, v_reversal_id, line_number, account_id, description, credit, debit
  FROM public.journal_lines
  WHERE journal_id = v_original.id
  ORDER BY line_number;

  PERFORM public.post_journal(v_reversal_id);

  UPDATE public.journal_entries
  SET status = 'reversed'
  WHERE id = v_original.id AND status = 'posted';

  INSERT INTO public.journal_reversals (
    company_id, original_journal_id, reversal_journal_id, reason, reversed_by
  ) VALUES (
    v_original.company_id, v_original.id, v_reversal_id, trim(p_reason), auth.uid()
  );

  PERFORM public.write_audit(
    v_original.company_id, 'journal.reversed', 'journal_entry', v_original.id::text,
    jsonb_build_object('status', 'posted'),
    jsonb_build_object('status', 'reversed', 'reversal_journal_id', v_reversal_id)
  );
  RETURN v_reversal_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.post_opening_balances(
  p_company_id uuid,
  p_fiscal_year_id uuid,
  p_journal_date date,
  p_lines jsonb
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_journal_id uuid;
  v_line jsonb;
  v_index integer := 0;
  v_year public.fiscal_years%ROWTYPE;
BEGIN
  PERFORM public.require_permission(p_company_id, 'opening_balance.post');

  SELECT * INTO v_year FROM public.fiscal_years WHERE id = p_fiscal_year_id AND company_id = p_company_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'fiscal year not found'; END IF;
  IF p_journal_date < v_year.starts_on OR p_journal_date > v_year.ends_on THEN
    RAISE EXCEPTION 'opening balance date must fall in the fiscal year';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.journal_entries
    WHERE company_id = p_company_id
      AND fiscal_year_id = p_fiscal_year_id
      AND source_type = 'opening_balance'
      AND status = 'posted'
  ) THEN
    RAISE EXCEPTION 'opening balances are already posted for this fiscal year';
  END IF;
  IF jsonb_typeof(p_lines) <> 'array' OR jsonb_array_length(p_lines) < 2 THEN
    RAISE EXCEPTION 'opening balances require at least two lines';
  END IF;

  INSERT INTO public.journal_entries (
    company_id, fiscal_year_id, journal_date, description, source_type, status, created_by
  ) VALUES (
    p_company_id, p_fiscal_year_id, p_journal_date, 'Opening balances', 'opening_balance', 'draft', auth.uid()
  )
  RETURNING id INTO v_journal_id;

  FOR v_line IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
    v_index := v_index + 1;
    INSERT INTO public.journal_lines (
      company_id, journal_id, line_number, account_id, description, debit, credit
    ) VALUES (
      p_company_id,
      v_journal_id,
      v_index,
      (v_line ->> 'account_id')::uuid,
      COALESCE(v_line ->> 'description', 'Opening balance'),
      COALESCE((v_line ->> 'debit')::numeric(20,4), 0),
      COALESCE((v_line ->> 'credit')::numeric(20,4), 0)
    );
  END LOOP;

  PERFORM public.post_journal(v_journal_id);
  PERFORM public.write_audit(
    p_company_id, 'opening_balance.posted', 'journal_entry', v_journal_id::text, NULL,
    jsonb_build_object('fiscal_year_id', p_fiscal_year_id, 'source', 'opening_balance')
  );
  RETURN v_journal_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.close_fiscal_period(p_period_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_period public.fiscal_periods%ROWTYPE;
  v_debit numeric(20,4);
  v_credit numeric(20,4);
BEGIN
  SELECT * INTO v_period FROM public.fiscal_periods WHERE id = p_period_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'fiscal period not found'; END IF;
  PERFORM public.require_permission(v_period.company_id, 'period.close');
  IF v_period.status = 'closed' THEN
    RAISE EXCEPTION 'period is already closed';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.journal_entries
    WHERE company_id = v_period.company_id
      AND status = 'draft'
      AND journal_date BETWEEN v_period.starts_on AND v_period.ends_on
  ) THEN
    RAISE EXCEPTION 'period has unposted journals';
  END IF;

  SELECT COALESCE(sum(jl.debit), 0), COALESCE(sum(jl.credit), 0)
    INTO v_debit, v_credit
  FROM public.journal_lines jl
  JOIN public.journal_entries je ON je.id = jl.journal_id
  WHERE je.company_id = v_period.company_id
    AND je.status IN ('posted', 'reversed')
    AND je.journal_date BETWEEN v_period.starts_on AND v_period.ends_on;

  IF v_debit <> v_credit THEN
    RAISE EXCEPTION 'period is out of balance';
  END IF;

  UPDATE public.fiscal_periods
  SET status = 'closed', closed_at = now(), closed_by = auth.uid()
  WHERE id = p_period_id;

  PERFORM public.write_audit(
    v_period.company_id, 'period.closed', 'fiscal_period', p_period_id::text, NULL, NULL
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.reopen_fiscal_period(p_period_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_period public.fiscal_periods%ROWTYPE;
BEGIN
  SELECT * INTO v_period FROM public.fiscal_periods WHERE id = p_period_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'fiscal period not found'; END IF;
  PERFORM public.require_permission(v_period.company_id, 'period.reopen');
  IF v_period.status <> 'closed' THEN
    RAISE EXCEPTION 'only a closed period can be reopened';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.fiscal_periods
    WHERE fiscal_year_id = v_period.fiscal_year_id
      AND period_number > v_period.period_number
      AND status = 'closed'
  ) THEN
    RAISE EXCEPTION 'reopen later closed periods first';
  END IF;

  UPDATE public.fiscal_periods
  SET status = 'open',
      locked_at = NULL,
      locked_by = NULL,
      closed_at = NULL,
      closed_by = NULL
  WHERE id = p_period_id;

  PERFORM public.write_audit(
    v_period.company_id, 'period.reopened', 'fiscal_period', p_period_id::text, NULL, NULL
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.general_ledger(
  p_company_id uuid,
  p_account_id uuid DEFAULT NULL,
  p_from date DEFAULT NULL,
  p_to date DEFAULT NULL,
  p_fiscal_year_id uuid DEFAULT NULL,
  p_fiscal_period_id uuid DEFAULT NULL,
  p_journal_number text DEFAULT NULL,
  p_source_type text DEFAULT NULL
)
RETURNS TABLE (
  account_id uuid,
  account_code text,
  account_name text,
  journal_id uuid,
  journal_number text,
  journal_date date,
  source_type text,
  line_description text,
  opening_balance numeric(20,4),
  debit numeric(20,4),
  credit numeric(20,4),
  closing_balance numeric(20,4)
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_from date := p_from;
  v_to date := p_to;
BEGIN
  PERFORM public.require_permission(p_company_id, 'report.read');

  IF p_fiscal_period_id IS NOT NULL THEN
    SELECT starts_on, ends_on INTO v_from, v_to
    FROM public.fiscal_periods
    WHERE id = p_fiscal_period_id AND company_id = p_company_id;
  ELSIF p_fiscal_year_id IS NOT NULL AND v_from IS NULL THEN
    SELECT starts_on, ends_on INTO v_from, v_to
    FROM public.fiscal_years
    WHERE id = p_fiscal_year_id AND company_id = p_company_id;
  END IF;

  RETURN QUERY
  WITH scoped AS (
    SELECT
      a.id AS account_id,
      a.code,
      a.name,
      je.id AS journal_id,
      je.journal_number,
      je.journal_date,
      je.source_type,
      jl.description,
      jl.debit,
      jl.credit
    FROM public.journal_lines jl
    JOIN public.journal_entries je ON je.id = jl.journal_id
    JOIN public.chart_of_accounts a ON a.id = jl.account_id
    WHERE je.company_id = p_company_id
      AND je.status IN ('posted', 'reversed')
      AND (p_account_id IS NULL OR a.id = p_account_id)
      AND (p_journal_number IS NULL OR je.journal_number = p_journal_number)
      AND (p_source_type IS NULL OR je.source_type = p_source_type)
      AND (v_to IS NULL OR je.journal_date <= v_to)
  ),
  opening AS (
    SELECT s.account_id, COALESCE(sum(s.debit - s.credit), 0)::numeric(20,4) AS opening_balance
    FROM scoped s
    WHERE v_from IS NOT NULL AND s.journal_date < v_from
    GROUP BY s.account_id
  )
  SELECT
    s.account_id,
    s.code,
    s.name,
    s.journal_id,
    s.journal_number,
    s.journal_date,
    s.source_type,
    s.description,
    COALESCE(o.opening_balance, 0)::numeric(20,4),
    s.debit,
    s.credit,
    (
      COALESCE(o.opening_balance, 0)
      + sum(s.debit - s.credit) OVER (
          PARTITION BY s.account_id
          ORDER BY s.journal_date, s.journal_number, s.journal_id
          ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
        )
    )::numeric(20,4)
  FROM scoped s
  LEFT JOIN opening o ON o.account_id = s.account_id
  WHERE v_from IS NULL OR s.journal_date >= v_from
  ORDER BY s.code, s.journal_date, s.journal_number;
END;
$$;

CREATE OR REPLACE FUNCTION public.trial_balance(
  p_company_id uuid,
  p_as_of date DEFAULT NULL,
  p_fiscal_period_id uuid DEFAULT NULL,
  p_compare_period_id uuid DEFAULT NULL
)
RETURNS TABLE (
  account_code text,
  account_name text,
  opening_debit numeric(20,4),
  opening_credit numeric(20,4),
  period_debit numeric(20,4),
  period_credit numeric(20,4),
  closing_debit numeric(20,4),
  closing_credit numeric(20,4),
  compare_period_debit numeric(20,4),
  compare_period_credit numeric(20,4)
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_from date;
  v_to date;
  v_compare_from date;
  v_compare_to date;
BEGIN
  PERFORM public.require_permission(p_company_id, 'report.read');

  IF p_fiscal_period_id IS NOT NULL THEN
    SELECT starts_on, ends_on INTO v_from, v_to
    FROM public.fiscal_periods
    WHERE id = p_fiscal_period_id AND company_id = p_company_id;
    IF v_from IS NULL THEN RAISE EXCEPTION 'fiscal period not found'; END IF;
  ELSIF p_as_of IS NOT NULL THEN
    SELECT fy.starts_on INTO v_from
    FROM public.fiscal_years fy
    WHERE fy.company_id = p_company_id
      AND p_as_of BETWEEN fy.starts_on AND fy.ends_on;
    IF v_from IS NULL THEN
      RAISE EXCEPTION 'as-of date does not belong to a fiscal year';
    END IF;
    v_to := p_as_of;
  ELSE
    RAISE EXCEPTION 'trial balance requires an as-of date or a fiscal period';
  END IF;

  IF p_compare_period_id IS NOT NULL THEN
    SELECT starts_on, ends_on INTO v_compare_from, v_compare_to
    FROM public.fiscal_periods
    WHERE id = p_compare_period_id AND company_id = p_company_id;
  END IF;

  RETURN QUERY
  WITH activity AS (
    SELECT
      a.id,
      a.code,
      a.name,
      COALESCE(sum(jl.debit - jl.credit) FILTER (
        WHERE je.journal_date < v_from
      ), 0) AS opening_net,
      COALESCE(sum(jl.debit) FILTER (
        WHERE je.journal_date BETWEEN v_from AND v_to
      ), 0) AS period_debit,
      COALESCE(sum(jl.credit) FILTER (
        WHERE je.journal_date BETWEEN v_from AND v_to
      ), 0) AS period_credit,
      COALESCE(sum(jl.debit) FILTER (
        WHERE v_compare_from IS NOT NULL AND je.journal_date BETWEEN v_compare_from AND v_compare_to
      ), 0) AS compare_debit,
      COALESCE(sum(jl.credit) FILTER (
        WHERE v_compare_from IS NOT NULL AND je.journal_date BETWEEN v_compare_from AND v_compare_to
      ), 0) AS compare_credit
    FROM public.chart_of_accounts a
    LEFT JOIN public.journal_lines jl ON jl.account_id = a.id AND jl.company_id = p_company_id
    LEFT JOIN public.journal_entries je
      ON je.id = jl.journal_id
     AND je.status IN ('posted', 'reversed')
    WHERE a.company_id = p_company_id
    GROUP BY a.id, a.code, a.name
  )
  SELECT
    activity.code,
    activity.name,
    CASE WHEN activity.opening_net > 0 THEN activity.opening_net ELSE 0 END::numeric(20,4),
    CASE WHEN activity.opening_net < 0 THEN -activity.opening_net ELSE 0 END::numeric(20,4),
    activity.period_debit::numeric(20,4),
    activity.period_credit::numeric(20,4),
    CASE
      WHEN activity.opening_net + activity.period_debit - activity.period_credit > 0
        THEN (activity.opening_net + activity.period_debit - activity.period_credit)
      ELSE 0
    END::numeric(20,4),
    CASE
      WHEN activity.opening_net + activity.period_debit - activity.period_credit < 0
        THEN -(activity.opening_net + activity.period_debit - activity.period_credit)
      ELSE 0
    END::numeric(20,4),
    activity.compare_debit::numeric(20,4),
    activity.compare_credit::numeric(20,4)
  FROM activity
  WHERE activity.opening_net <> 0
     OR activity.period_debit <> 0
     OR activity.period_credit <> 0
     OR activity.compare_debit <> 0
     OR activity.compare_credit <> 0
  ORDER BY activity.code;
END;
$$;

REVOKE ALL ON FUNCTION public.next_document_number(uuid, text, text) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.assert_journal_ready(uuid) FROM PUBLIC, authenticated, anon;

GRANT EXECUTE ON FUNCTION public.create_fiscal_year(uuid, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.lock_fiscal_period(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.unlock_fiscal_period(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.post_journal(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.cancel_draft_journal(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reverse_journal(uuid, date, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.post_opening_balances(uuid, uuid, date, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.close_fiscal_period(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reopen_fiscal_period(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.general_ledger(uuid, uuid, date, date, uuid, uuid, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.trial_balance(uuid, date, uuid, uuid) TO authenticated;

INSERT INTO public.schema_migrations (version)
VALUES ('202612230006_phase1_accounting_functions')
ON CONFLICT (version) DO NOTHING;
