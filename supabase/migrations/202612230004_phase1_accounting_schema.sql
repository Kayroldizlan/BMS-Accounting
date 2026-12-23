-- Phase 1 accounting schema.
-- Phase 0 migrations are unchanged. accounting_periods remains as the Phase 0
-- placeholder; fiscal_years and fiscal_periods are the posting calendar.
-- No sample companies, journals, or balances are inserted.

INSERT INTO public.permissions (code, description) VALUES
  ('account.read', 'View the chart of accounts'),
  ('account.manage', 'Create and maintain the chart of accounts'),
  ('period.close', 'Close an accounting period'),
  ('period.reopen', 'Reopen a closed accounting period'),
  ('opening_balance.post', 'Post opening balances')
ON CONFLICT (code) DO NOTHING;

INSERT INTO public.role_permissions (role_code, permission_code)
SELECT role_code, permission_code
FROM (
  VALUES
    ('owner', 'account.read'),
    ('owner', 'account.manage'),
    ('owner', 'period.close'),
    ('owner', 'period.reopen'),
    ('owner', 'opening_balance.post'),
    ('admin', 'account.read'),
    ('admin', 'account.manage'),
    ('admin', 'period.close'),
    ('admin', 'period.reopen'),
    ('admin', 'opening_balance.post'),
    ('accountant', 'account.read'),
    ('accountant', 'account.manage'),
    ('accountant', 'period.close'),
    ('accountant', 'opening_balance.post'),
    ('bookkeeper', 'account.read'),
    ('auditor', 'account.read'),
    ('viewer', 'account.read')
) AS grants(role_code, permission_code)
ON CONFLICT DO NOTHING;

CREATE TABLE public.account_categories (
  code text PRIMARY KEY,
  name text NOT NULL,
  statement text NOT NULL CHECK (statement IN ('balance_sheet', 'profit_and_loss')),
  normal_balance text NOT NULL CHECK (normal_balance IN ('debit', 'credit'))
);

CREATE TABLE public.account_types (
  code text PRIMARY KEY,
  category_code text NOT NULL REFERENCES public.account_categories (code),
  name text NOT NULL,
  normal_balance text NOT NULL CHECK (normal_balance IN ('debit', 'credit'))
);

INSERT INTO public.account_categories (code, name, statement, normal_balance) VALUES
  ('asset', 'Asset', 'balance_sheet', 'debit'),
  ('liability', 'Liability', 'balance_sheet', 'credit'),
  ('equity', 'Equity', 'balance_sheet', 'credit'),
  ('revenue', 'Revenue', 'profit_and_loss', 'credit'),
  ('cost_of_sales', 'Cost of Sales', 'profit_and_loss', 'debit'),
  ('expense', 'Expense', 'profit_and_loss', 'debit');

INSERT INTO public.account_types (code, category_code, name, normal_balance) VALUES
  ('bank', 'asset', 'Bank', 'debit'),
  ('receivable', 'asset', 'Receivable', 'debit'),
  ('current_asset', 'asset', 'Current asset', 'debit'),
  ('non_current_asset', 'asset', 'Non-current asset', 'debit'),
  ('payable', 'liability', 'Payable', 'credit'),
  ('current_liability', 'liability', 'Current liability', 'credit'),
  ('non_current_liability', 'liability', 'Non-current liability', 'credit'),
  ('equity', 'equity', 'Equity', 'credit'),
  ('operating_revenue', 'revenue', 'Operating revenue', 'credit'),
  ('other_income', 'revenue', 'Other income', 'credit'),
  ('cost_of_sales', 'cost_of_sales', 'Cost of sales', 'debit'),
  ('operating_expense', 'expense', 'Operating expense', 'debit'),
  ('other_expense', 'expense', 'Other expense', 'debit');

CREATE TABLE public.chart_of_accounts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  code text NOT NULL CHECK (char_length(trim(code)) > 0),
  name text NOT NULL CHECK (char_length(trim(name)) > 0),
  account_type_code text NOT NULL REFERENCES public.account_types (code),
  parent_id uuid REFERENCES public.chart_of_accounts (id),
  normal_balance text NOT NULL CHECK (normal_balance IN ('debit', 'credit')),
  is_active boolean NOT NULL DEFAULT true,
  is_control boolean NOT NULL DEFAULT false,
  is_system boolean NOT NULL DEFAULT false,
  is_postable boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, code),
  CHECK (parent_id IS DISTINCT FROM id),
  CHECK (NOT is_control OR NOT is_postable)
);

CREATE INDEX chart_of_accounts_company_idx ON public.chart_of_accounts (company_id, code);

CREATE TABLE public.fiscal_years (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  label text NOT NULL,
  starts_on date NOT NULL,
  ends_on date NOT NULL,
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'closed')),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, label),
  CHECK (starts_on < ends_on),
  CHECK (EXTRACT(MONTH FROM starts_on) = 4 AND EXTRACT(DAY FROM starts_on) = 1),
  CHECK (EXTRACT(MONTH FROM ends_on) = 3 AND EXTRACT(DAY FROM ends_on) = 31),
  CHECK (ends_on = (starts_on + INTERVAL '1 year' - INTERVAL '1 day')::date)
);

CREATE TABLE public.fiscal_periods (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  fiscal_year_id uuid NOT NULL REFERENCES public.fiscal_years (id),
  period_number smallint NOT NULL CHECK (period_number BETWEEN 1 AND 12),
  starts_on date NOT NULL,
  ends_on date NOT NULL,
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'locked', 'closed')),
  locked_at timestamptz,
  locked_by uuid REFERENCES public.profiles (id),
  closed_at timestamptz,
  closed_by uuid REFERENCES public.profiles (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (fiscal_year_id, period_number),
  UNIQUE (company_id, starts_on),
  CHECK (starts_on <= ends_on),
  CHECK (
    (status = 'open' AND locked_at IS NULL AND locked_by IS NULL AND closed_at IS NULL AND closed_by IS NULL)
    OR (status = 'locked' AND locked_at IS NOT NULL AND locked_by IS NOT NULL AND closed_at IS NULL AND closed_by IS NULL)
    OR (status = 'closed' AND closed_at IS NOT NULL AND closed_by IS NOT NULL)
  )
);

CREATE TABLE public.journal_entries (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  branch_id uuid REFERENCES public.branches (id),
  fiscal_year_id uuid REFERENCES public.fiscal_years (id),
  fiscal_period_id uuid REFERENCES public.fiscal_periods (id),
  journal_number text,
  journal_date date NOT NULL,
  description text NOT NULL DEFAULT '',
  source_type text NOT NULL DEFAULT 'manual'
    CHECK (source_type IN ('manual', 'opening_balance', 'reversal')),
  status text NOT NULL DEFAULT 'draft'
    CHECK (status IN ('draft', 'posted', 'reversed', 'cancelled')),
  reversal_of_id uuid REFERENCES public.journal_entries (id),
  created_by uuid REFERENCES public.profiles (id),
  posted_by uuid REFERENCES public.profiles (id),
  posted_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  CHECK (
    (status = 'draft' AND posted_at IS NULL AND posted_by IS NULL AND journal_number IS NULL)
    OR (status = 'cancelled' AND posted_at IS NULL AND posted_by IS NULL)
    OR (status IN ('posted', 'reversed') AND posted_at IS NOT NULL AND posted_by IS NOT NULL AND journal_number IS NOT NULL)
  )
);

CREATE UNIQUE INDEX journal_entries_company_number_uidx
  ON public.journal_entries (company_id, journal_number)
  WHERE journal_number IS NOT NULL;

CREATE UNIQUE INDEX journal_entries_one_posted_opening
  ON public.journal_entries (company_id, fiscal_year_id)
  WHERE source_type = 'opening_balance' AND status = 'posted';

CREATE TABLE public.journal_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  journal_id uuid NOT NULL REFERENCES public.journal_entries (id),
  line_number integer NOT NULL CHECK (line_number >= 1),
  account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id),
  description text NOT NULL DEFAULT '',
  debit numeric(20,4) NOT NULL DEFAULT 0,
  credit numeric(20,4) NOT NULL DEFAULT 0,
  UNIQUE (journal_id, line_number),
  CHECK (debit >= 0 AND credit >= 0),
  CHECK (NOT (debit > 0 AND credit > 0)),
  CHECK (debit > 0 OR credit > 0),
  CHECK (debit = round(debit, 4) AND credit = round(credit, 4))
);

CREATE INDEX journal_lines_account_idx ON public.journal_lines (company_id, account_id);
CREATE INDEX journal_entries_company_date_idx ON public.journal_entries (company_id, journal_date, status);

CREATE TABLE public.journal_reversals (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  original_journal_id uuid NOT NULL UNIQUE REFERENCES public.journal_entries (id),
  reversal_journal_id uuid NOT NULL UNIQUE REFERENCES public.journal_entries (id),
  reason text NOT NULL CHECK (char_length(trim(reason)) > 0),
  reversed_by uuid NOT NULL REFERENCES public.profiles (id),
  reversed_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.journal_attachments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  journal_id uuid NOT NULL REFERENCES public.journal_entries (id),
  storage_path text NOT NULL,
  file_name text NOT NULL,
  content_type text,
  uploaded_by uuid REFERENCES public.profiles (id),
  created_at timestamptz NOT NULL DEFAULT now()
);

INSERT INTO public.schema_migrations (version)
VALUES ('202612230004_phase1_accounting_schema')
ON CONFLICT (version) DO NOTHING;
