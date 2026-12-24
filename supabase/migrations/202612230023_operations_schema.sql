-- Operations, inventory, and reporting schema.
-- Migrations 202612230001 through 202612230022 are not modified.

ALTER TABLE public.journal_entries DROP CONSTRAINT IF EXISTS journal_entries_source_type_check;
ALTER TABLE public.journal_entries
  ADD CONSTRAINT journal_entries_source_type_check
  CHECK (source_type IN (
    'manual', 'opening_balance', 'reversal',
    'sales_invoice', 'sales_credit_note', 'sales_debit_note',
    'customer_receipt', 'customer_refund', 'ar_opening_balance',
    'supplier_bill', 'supplier_credit_note', 'supplier_debit_note',
    'supplier_payment', 'supplier_payment_allocation', 'ap_opening_balance',
    'cash_sale', 'expense', 'payment_voucher', 'cash_transfer',
    'stock_receipt', 'stock_adjustment', 'fixed_asset', 'equity_event',
    'loan_event', 'other_income', 'daily_close'
  ));

INSERT INTO public.permissions (code, description) VALUES
  ('inventory.read', 'View products and stock movements'),
  ('inventory.manage', 'Create products and post stock movements'),
  ('ops.cash_sale.post', 'Post cash sales'),
  ('ops.expense.create', 'Create expenses and payment vouchers'),
  ('ops.expense.post', 'Post expenses and payment vouchers'),
  ('ops.transfer.post', 'Post cash and bank transfers'),
  ('ops.reconcile', 'Reconcile bank statement lines'),
  ('ops.daily_close', 'Record daily shop close'),
  ('ops.asset.manage', 'Maintain and post fixed assets'),
  ('ops.equity.post', 'Post capital, drawings, loans, and other income')
ON CONFLICT (code) DO NOTHING;

INSERT INTO public.role_permissions (role_code, permission_code)
SELECT r.role_code, p.code
FROM public.permissions p
CROSS JOIN (VALUES ('owner'), ('admin'), ('accountant')) AS r(role_code)
WHERE p.code IN (
  'inventory.read', 'inventory.manage', 'ops.cash_sale.post', 'ops.expense.create',
  'ops.expense.post', 'ops.transfer.post', 'ops.reconcile', 'ops.daily_close',
  'ops.asset.manage', 'ops.equity.post'
)
ON CONFLICT DO NOTHING;

INSERT INTO public.role_permissions (role_code, permission_code) VALUES
  ('bookkeeper', 'inventory.read'),
  ('bookkeeper', 'inventory.manage'),
  ('bookkeeper', 'ops.cash_sale.post'),
  ('bookkeeper', 'ops.expense.create'),
  ('bookkeeper', 'ops.daily_close'),
  ('auditor', 'inventory.read'),
  ('viewer', 'inventory.read')
ON CONFLICT DO NOTHING;

CREATE TABLE public.ops_settings (
  company_id uuid PRIMARY KEY REFERENCES public.companies (id),
  cash_account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id),
  bank_account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id),
  inventory_account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id),
  cogs_account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id),
  revenue_account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id),
  expense_account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id),
  capital_account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id),
  drawings_account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id),
  other_income_account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id),
  asset_account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id),
  accum_dep_account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id),
  dep_expense_account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id),
  loan_account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id)
);

CREATE TABLE public.products (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  sku text NOT NULL,
  name text NOT NULL,
  product_type text NOT NULL CHECK (product_type IN ('goods', 'service')),
  unit_of_measure text NOT NULL DEFAULT 'unit',
  sale_price numeric(20,4) NOT NULL DEFAULT 0 CHECK (sale_price >= 0),
  cost_price numeric(20,4) NOT NULL DEFAULT 0 CHECK (cost_price >= 0),
  track_stock boolean NOT NULL DEFAULT false,
  quantity_on_hand numeric(20,4) NOT NULL DEFAULT 0,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, sku),
  CHECK (product_type = 'service' OR track_stock OR quantity_on_hand = 0)
);

CREATE TABLE public.stock_movements (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  product_id uuid NOT NULL REFERENCES public.products (id),
  movement_date date NOT NULL,
  movement_type text NOT NULL CHECK (movement_type IN ('receipt', 'issue', 'adjustment', 'sale')),
  quantity numeric(20,4) NOT NULL CHECK (quantity <> 0),
  unit_cost numeric(20,4) NOT NULL DEFAULT 0 CHECK (unit_cost >= 0),
  reference text,
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'posted', 'reversed')),
  journal_id uuid REFERENCES public.journal_entries (id),
  created_by uuid REFERENCES public.profiles (id),
  posted_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.cash_sales (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  sale_number text,
  sale_date date NOT NULL,
  method text NOT NULL CHECK (method IN ('cash', 'bank')),
  description text NOT NULL,
  amount numeric(20,4) NOT NULL CHECK (amount > 0),
  product_id uuid REFERENCES public.products (id),
  quantity numeric(20,4),
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'posted', 'reversed')),
  journal_id uuid REFERENCES public.journal_entries (id),
  created_by uuid REFERENCES public.profiles (id),
  posted_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, sale_number)
);

CREATE TABLE public.expenses (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  expense_number text,
  expense_date date NOT NULL,
  payee text NOT NULL,
  description text NOT NULL,
  amount numeric(20,4) NOT NULL CHECK (amount > 0),
  method text NOT NULL CHECK (method IN ('cash', 'bank')),
  expense_account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id),
  document_kind text NOT NULL DEFAULT 'expense' CHECK (document_kind IN ('expense', 'voucher')),
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'posted', 'reversed')),
  journal_id uuid REFERENCES public.journal_entries (id),
  created_by uuid REFERENCES public.profiles (id),
  posted_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, expense_number)
);

CREATE TABLE public.cash_transfers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  transfer_number text,
  transfer_date date NOT NULL,
  from_account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id),
  to_account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id),
  amount numeric(20,4) NOT NULL CHECK (amount > 0),
  description text NOT NULL DEFAULT '',
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'posted', 'reversed')),
  journal_id uuid REFERENCES public.journal_entries (id),
  created_by uuid REFERENCES public.profiles (id),
  posted_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, transfer_number),
  CHECK (from_account_id <> to_account_id)
);

CREATE TABLE public.bank_statement_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id),
  statement_date date NOT NULL,
  description text NOT NULL,
  amount numeric(20,4) NOT NULL,
  matched_journal_line_id uuid REFERENCES public.journal_lines (id),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.daily_closings (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  closing_date date NOT NULL,
  counted_cash numeric(20,4) NOT NULL CHECK (counted_cash >= 0),
  book_cash numeric(20,4) NOT NULL,
  variance numeric(20,4) NOT NULL,
  notes text NOT NULL DEFAULT '',
  status text NOT NULL DEFAULT 'posted' CHECK (status IN ('posted', 'reversed')),
  journal_id uuid REFERENCES public.journal_entries (id),
  created_by uuid REFERENCES public.profiles (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, closing_date)
);

CREATE TABLE public.fixed_assets (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  asset_code text NOT NULL,
  name text NOT NULL,
  acquired_on date NOT NULL,
  cost numeric(20,4) NOT NULL CHECK (cost > 0),
  residual_value numeric(20,4) NOT NULL DEFAULT 0 CHECK (residual_value >= 0),
  useful_life_months integer NOT NULL CHECK (useful_life_months > 0),
  accumulated_depreciation numeric(20,4) NOT NULL DEFAULT 0,
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'posted', 'disposed', 'reversed')),
  journal_id uuid REFERENCES public.journal_entries (id),
  created_by uuid REFERENCES public.profiles (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, asset_code)
);

CREATE TABLE public.equity_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  event_number text,
  event_date date NOT NULL,
  event_type text NOT NULL CHECK (event_type IN ('capital', 'drawing', 'loan_in', 'loan_repay', 'other_income')),
  amount numeric(20,4) NOT NULL CHECK (amount > 0),
  method text NOT NULL CHECK (method IN ('cash', 'bank')),
  description text NOT NULL,
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'posted', 'reversed')),
  journal_id uuid REFERENCES public.journal_entries (id),
  created_by uuid REFERENCES public.profiles (id),
  posted_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, event_number)
);

CREATE INDEX products_company_idx ON public.products (company_id, sku);
CREATE INDEX stock_movements_company_idx ON public.stock_movements (company_id, movement_date);
CREATE INDEX expenses_company_idx ON public.expenses (company_id, expense_date);
CREATE INDEX cash_sales_company_idx ON public.cash_sales (company_id, sale_date);

INSERT INTO public.schema_migrations (version)
VALUES ('202612230023_operations_schema')
ON CONFLICT (version) DO NOTHING;
