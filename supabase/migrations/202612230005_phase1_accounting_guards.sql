-- Phase 1 integrity guards. Posted journals and their lines are immutable.

CREATE OR REPLACE FUNCTION public.guard_chart_account()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  v_parent public.chart_of_accounts%ROWTYPE;
  v_walk uuid;
  v_depth integer := 0;
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF OLD.is_system THEN
      RAISE EXCEPTION 'system accounts cannot be deleted';
    END IF;
    IF EXISTS (
      SELECT 1
      FROM public.journal_lines jl
      JOIN public.journal_entries je ON je.id = jl.journal_id
      WHERE jl.account_id = OLD.id
        AND je.status IN ('posted', 'reversed')
    ) THEN
      RAISE EXCEPTION 'account used in a posted transaction cannot be deleted';
    END IF;
    RETURN OLD;
  END IF;

  IF NEW.parent_id IS NOT NULL THEN
    SELECT * INTO v_parent FROM public.chart_of_accounts WHERE id = NEW.parent_id;
    IF NOT FOUND OR v_parent.company_id <> NEW.company_id THEN
      RAISE EXCEPTION 'parent account must belong to the same company';
    END IF;
    v_walk := NEW.parent_id;
    WHILE v_walk IS NOT NULL LOOP
      v_depth := v_depth + 1;
      IF v_depth > 32 OR v_walk = NEW.id THEN
        RAISE EXCEPTION 'account hierarchy cannot contain a cycle';
      END IF;
      SELECT parent_id INTO v_walk FROM public.chart_of_accounts WHERE id = v_walk;
    END LOOP;
  END IF;

  RETURN NEW;
END;
$$;

CREATE TRIGGER chart_of_accounts_guard
  BEFORE INSERT OR UPDATE OR DELETE ON public.chart_of_accounts
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_chart_account();

CREATE OR REPLACE FUNCTION public.guard_fiscal_overlap()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF TG_TABLE_NAME = 'fiscal_years' THEN
    IF EXISTS (
      SELECT 1 FROM public.fiscal_years
      WHERE company_id = NEW.company_id
        AND id IS DISTINCT FROM NEW.id
        AND daterange(starts_on, ends_on, '[]') && daterange(NEW.starts_on, NEW.ends_on, '[]')
    ) THEN
      RAISE EXCEPTION 'fiscal years cannot overlap';
    END IF;
  ELSE
    IF EXISTS (
      SELECT 1 FROM public.fiscal_periods
      WHERE company_id = NEW.company_id
        AND id IS DISTINCT FROM NEW.id
        AND daterange(starts_on, ends_on, '[]') && daterange(NEW.starts_on, NEW.ends_on, '[]')
    ) THEN
      RAISE EXCEPTION 'fiscal periods cannot overlap';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER fiscal_years_no_overlap
  BEFORE INSERT OR UPDATE ON public.fiscal_years
  FOR EACH ROW EXECUTE FUNCTION public.guard_fiscal_overlap();

CREATE TRIGGER fiscal_periods_no_overlap
  BEFORE INSERT OR UPDATE ON public.fiscal_periods
  FOR EACH ROW EXECUTE FUNCTION public.guard_fiscal_overlap();

CREATE OR REPLACE FUNCTION public.guard_journal_entry()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF OLD.status IN ('posted', 'reversed') THEN
      RAISE EXCEPTION 'posted journals cannot be deleted';
    END IF;
    RETURN OLD;
  END IF;

  IF TG_OP = 'UPDATE' AND OLD.status IN ('posted', 'reversed') THEN
    IF NEW.status = 'reversed'
       AND OLD.status = 'posted'
       AND NEW.company_id = OLD.company_id
       AND NEW.journal_number = OLD.journal_number
       AND NEW.journal_date = OLD.journal_date
       AND NEW.posted_at = OLD.posted_at
       AND NEW.posted_by = OLD.posted_by
       AND NEW.source_type = OLD.source_type THEN
      RETURN NEW;
    END IF;
    RAISE EXCEPTION 'posted journals are immutable';
  END IF;

  IF NEW.branch_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.branches
    WHERE id = NEW.branch_id AND company_id = NEW.company_id
  ) THEN
    RAISE EXCEPTION 'branch must belong to the journal company';
  END IF;

  RETURN NEW;
END;
$$;

CREATE TRIGGER journal_entries_guard
  BEFORE INSERT OR UPDATE OR DELETE ON public.journal_entries
  FOR EACH ROW EXECUTE FUNCTION public.guard_journal_entry();

CREATE OR REPLACE FUNCTION public.guard_journal_line()
RETURNS trigger
LANGUAGE plpgsql
AS $$
DECLARE
  v_journal public.journal_entries%ROWTYPE;
  v_account public.chart_of_accounts%ROWTYPE;
  v_journal_id uuid;
BEGIN
  v_journal_id := COALESCE(NEW.journal_id, OLD.journal_id);
  SELECT * INTO v_journal FROM public.journal_entries WHERE id = v_journal_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'journal not found';
  END IF;
  IF v_journal.status <> 'draft' THEN
    RAISE EXCEPTION 'lines of a non-draft journal are immutable';
  END IF;

  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;

  IF NEW.company_id <> v_journal.company_id THEN
    RAISE EXCEPTION 'journal line company must match the journal';
  END IF;

  SELECT * INTO v_account FROM public.chart_of_accounts WHERE id = NEW.account_id;
  IF NOT FOUND OR v_account.company_id <> NEW.company_id THEN
    RAISE EXCEPTION 'journal line account must belong to the same company';
  END IF;

  RETURN NEW;
END;
$$;

CREATE TRIGGER journal_lines_guard
  BEFORE INSERT OR UPDATE OR DELETE ON public.journal_lines
  FOR EACH ROW EXECUTE FUNCTION public.guard_journal_line();

CREATE TRIGGER chart_of_accounts_touch
  BEFORE UPDATE ON public.chart_of_accounts
  FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();

CREATE TRIGGER journal_entries_touch
  BEFORE UPDATE ON public.journal_entries
  FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();

INSERT INTO public.schema_migrations (version)
VALUES ('202612230005_phase1_accounting_guards')
ON CONFLICT (version) DO NOTHING;
