-- Phase 1 row-level security. Business validation remains in database functions.

ALTER TABLE public.account_categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.account_types ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.chart_of_accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.fiscal_years ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.fiscal_periods ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.journal_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.journal_lines ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.journal_reversals ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.journal_attachments ENABLE ROW LEVEL SECURITY;

GRANT SELECT ON public.account_categories, public.account_types TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.chart_of_accounts TO authenticated;
GRANT SELECT ON public.fiscal_years, public.fiscal_periods TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.journal_entries TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.journal_lines TO authenticated;
GRANT SELECT ON public.journal_reversals TO authenticated;
GRANT SELECT, INSERT, DELETE ON public.journal_attachments TO authenticated;

CREATE POLICY account_categories_select ON public.account_categories
  FOR SELECT TO authenticated USING (true);
CREATE POLICY account_types_select ON public.account_types
  FOR SELECT TO authenticated USING (true);

CREATE POLICY chart_select ON public.chart_of_accounts
  FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'account.read'));
CREATE POLICY chart_insert ON public.chart_of_accounts
  FOR INSERT TO authenticated
  WITH CHECK (public.has_permission(company_id, 'account.manage'));
CREATE POLICY chart_update ON public.chart_of_accounts
  FOR UPDATE TO authenticated
  USING (public.has_permission(company_id, 'account.manage'))
  WITH CHECK (public.has_permission(company_id, 'account.manage'));
CREATE POLICY chart_delete ON public.chart_of_accounts
  FOR DELETE TO authenticated
  USING (public.has_permission(company_id, 'account.manage'));

CREATE POLICY fiscal_years_select ON public.fiscal_years
  FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'period.read'));
CREATE POLICY fiscal_periods_select ON public.fiscal_periods
  FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'period.read'));

CREATE POLICY journal_entries_select ON public.journal_entries
  FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'journal.read'));
CREATE POLICY journal_entries_insert ON public.journal_entries
  FOR INSERT TO authenticated
  WITH CHECK (
    public.has_permission(company_id, 'journal.draft')
    AND status = 'draft'
    AND journal_number IS NULL
    AND posted_at IS NULL
  );
CREATE POLICY journal_entries_update_draft ON public.journal_entries
  FOR UPDATE TO authenticated
  USING (public.has_permission(company_id, 'journal.draft') AND status = 'draft')
  WITH CHECK (public.has_permission(company_id, 'journal.draft') AND status = 'draft');
CREATE POLICY journal_entries_delete_draft ON public.journal_entries
  FOR DELETE TO authenticated
  USING (public.has_permission(company_id, 'journal.draft') AND status = 'draft');

CREATE POLICY journal_lines_select ON public.journal_lines
  FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'journal.read'));
CREATE POLICY journal_lines_write ON public.journal_lines
  FOR ALL TO authenticated
  USING (
    public.has_permission(company_id, 'journal.draft')
    AND EXISTS (
      SELECT 1 FROM public.journal_entries je
      WHERE je.id = journal_id AND je.status = 'draft' AND je.company_id = journal_lines.company_id
    )
  )
  WITH CHECK (
    public.has_permission(company_id, 'journal.draft')
    AND EXISTS (
      SELECT 1 FROM public.journal_entries je
      WHERE je.id = journal_id AND je.status = 'draft' AND je.company_id = journal_lines.company_id
    )
  );

CREATE POLICY journal_reversals_select ON public.journal_reversals
  FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'journal.read'));

CREATE POLICY journal_attachments_select ON public.journal_attachments
  FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'journal.read'));
CREATE POLICY journal_attachments_insert ON public.journal_attachments
  FOR INSERT TO authenticated
  WITH CHECK (
    public.has_permission(company_id, 'journal.draft')
    AND EXISTS (
      SELECT 1 FROM public.journal_entries je
      WHERE je.id = journal_id AND je.company_id = journal_attachments.company_id AND je.status = 'draft'
    )
  );

INSERT INTO public.schema_migrations (version)
VALUES ('202612230007_phase1_accounting_security')
ON CONFLICT (version) DO NOTHING;
