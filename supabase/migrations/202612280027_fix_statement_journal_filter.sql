-- Count only posted and reversed journals inside the requested dates.
-- The previous definitions put the status and date filters on a LEFT JOIN,
-- so draft, cancelled, and out-of-range journal lines were still summed.
-- No accounting rows are changed. Earlier migrations are left unchanged.

CREATE OR REPLACE FUNCTION public.profit_and_loss(p_company_id uuid, p_from date, p_to date)
RETURNS TABLE (
  account_code text,
  account_name text,
  category text,
  amount numeric(20,4)
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  PERFORM public.require_permission(p_company_id, 'report.read');
  RETURN QUERY
  WITH ledger AS (
    SELECT jl.account_id, SUM(jl.debit) AS debit, SUM(jl.credit) AS credit
    FROM public.journal_entries je
    JOIN public.journal_lines jl ON jl.journal_id = je.id AND jl.company_id = je.company_id
    WHERE je.company_id = p_company_id
      AND je.status IN ('posted', 'reversed')
      AND je.journal_date BETWEEN p_from AND p_to
    GROUP BY jl.account_id
  )
  SELECT
    a.code,
    a.name,
    c.code,
    CASE
      WHEN c.normal_balance = 'credit' THEN COALESCE(l.credit - l.debit, 0)
      ELSE COALESCE(l.debit - l.credit, 0)
    END::numeric(20,4)
  FROM public.chart_of_accounts a
  JOIN public.account_types t ON t.code = a.account_type_code
  JOIN public.account_categories c ON c.code = t.category_code
  LEFT JOIN ledger l ON l.account_id = a.id
  WHERE a.company_id = p_company_id
    AND c.statement = 'profit_and_loss'
  ORDER BY a.code;
END;
$$;

CREATE OR REPLACE FUNCTION public.balance_sheet(p_company_id uuid, p_as_of date)
RETURNS TABLE (
  account_code text,
  account_name text,
  category text,
  amount numeric(20,4)
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  PERFORM public.require_permission(p_company_id, 'report.read');
  RETURN QUERY
  WITH ledger AS (
    SELECT jl.account_id, SUM(jl.debit) AS debit, SUM(jl.credit) AS credit
    FROM public.journal_entries je
    JOIN public.journal_lines jl ON jl.journal_id = je.id AND jl.company_id = je.company_id
    WHERE je.company_id = p_company_id
      AND je.status IN ('posted', 'reversed')
      AND je.journal_date <= p_as_of
    GROUP BY jl.account_id
  )
  SELECT
    a.code,
    a.name,
    c.code,
    CASE
      WHEN c.normal_balance = 'credit' THEN COALESCE(l.credit - l.debit, 0)
      ELSE COALESCE(l.debit - l.credit, 0)
    END::numeric(20,4)
  FROM public.chart_of_accounts a
  JOIN public.account_types t ON t.code = a.account_type_code
  JOIN public.account_categories c ON c.code = t.category_code
  LEFT JOIN ledger l ON l.account_id = a.id
  WHERE a.company_id = p_company_id
    AND c.statement = 'balance_sheet'
  ORDER BY a.code;
END;
$$;

REVOKE ALL ON FUNCTION public.profit_and_loss(uuid, date, date) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.balance_sheet(uuid, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.profit_and_loss(uuid, date, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.balance_sheet(uuid, date) TO authenticated;

INSERT INTO public.schema_migrations (version)
VALUES ('202612280027_fix_statement_journal_filter')
ON CONFLICT (version) DO NOTHING;
