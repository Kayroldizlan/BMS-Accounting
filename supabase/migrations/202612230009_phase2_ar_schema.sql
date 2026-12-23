-- Phase 2 Accounts Receivable schema.
-- Phase 0 and Phase 1 migration files are not modified.

ALTER TABLE public.journal_entries DROP CONSTRAINT IF EXISTS journal_entries_source_type_check;
ALTER TABLE public.journal_entries
  ADD CONSTRAINT journal_entries_source_type_check
  CHECK (source_type IN (
    'manual', 'opening_balance', 'reversal',
    'sales_invoice', 'sales_credit_note', 'sales_debit_note',
    'customer_receipt', 'customer_refund', 'ar_opening_balance'
  ));

ALTER TABLE public.journal_entries ADD COLUMN IF NOT EXISTS source_id uuid;

CREATE UNIQUE INDEX IF NOT EXISTS journal_entries_source_posted_uidx
  ON public.journal_entries (company_id, source_type, source_id)
  WHERE source_id IS NOT NULL AND status = 'posted';

INSERT INTO public.permissions (code, description) VALUES
  ('ar.customer.read', 'View customers'),
  ('ar.customer.create', 'Create customers'),
  ('ar.customer.update', 'Update customers'),
  ('ar.quotation.create', 'Create and revise quotations'),
  ('ar.quotation.approve', 'Accept quotations and convert them to orders'),
  ('ar.order.create', 'Create and maintain sales orders'),
  ('ar.invoice.create', 'Create draft sales invoices'),
  ('ar.invoice.approve', 'Approve sales invoices'),
  ('ar.invoice.post', 'Post sales invoices'),
  ('ar.invoice.cancel', 'Cancel draft sales invoices'),
  ('ar.credit_note.create', 'Create credit notes'),
  ('ar.credit_note.post', 'Post credit notes'),
  ('ar.debit_note.create', 'Create debit notes'),
  ('ar.debit_note.post', 'Post debit notes'),
  ('ar.receipt.create', 'Create customer receipts'),
  ('ar.receipt.post', 'Post and cancel customer receipts'),
  ('ar.receipt.allocate', 'Allocate and unallocate receipts'),
  ('ar.receipt.refund', 'Refund customer receipts'),
  ('ar.statement.read', 'Read customer statements'),
  ('ar.aging.read', 'Read AR aging'),
  ('ar.myinvois.submit', 'Queue MyInvois submissions')
ON CONFLICT (code) DO NOTHING;

INSERT INTO public.role_permissions (role_code, permission_code)
SELECT r.role_code, p.code
FROM public.permissions p
CROSS JOIN (VALUES ('owner'), ('admin')) AS r(role_code)
WHERE p.code LIKE 'ar.%'
ON CONFLICT DO NOTHING;

INSERT INTO public.role_permissions (role_code, permission_code)
SELECT 'accountant', code FROM public.permissions WHERE code LIKE 'ar.%'
ON CONFLICT DO NOTHING;

INSERT INTO public.role_permissions (role_code, permission_code) VALUES
  ('bookkeeper', 'ar.customer.read'),
  ('bookkeeper', 'ar.customer.create'),
  ('bookkeeper', 'ar.customer.update'),
  ('bookkeeper', 'ar.quotation.create'),
  ('bookkeeper', 'ar.order.create'),
  ('bookkeeper', 'ar.invoice.create'),
  ('bookkeeper', 'ar.credit_note.create'),
  ('bookkeeper', 'ar.debit_note.create'),
  ('bookkeeper', 'ar.receipt.create'),
  ('bookkeeper', 'ar.statement.read'),
  ('auditor', 'ar.customer.read'),
  ('auditor', 'ar.statement.read'),
  ('auditor', 'ar.aging.read'),
  ('viewer', 'ar.statement.read'),
  ('viewer', 'ar.aging.read')
ON CONFLICT DO NOTHING;

CREATE TABLE public.payment_terms (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  code text NOT NULL,
  name text NOT NULL,
  days integer NOT NULL CHECK (days >= 0),
  UNIQUE (company_id, code)
);

CREATE TABLE public.tax_codes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  code text NOT NULL,
  name text NOT NULL,
  rate numeric(9,6) NOT NULL CHECK (rate >= 0),
  is_active boolean NOT NULL DEFAULT true,
  UNIQUE (company_id, code)
);

CREATE TABLE public.ar_settings (
  company_id uuid PRIMARY KEY REFERENCES public.companies (id),
  receivable_account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id),
  revenue_account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id),
  tax_account_id uuid REFERENCES public.chart_of_accounts (id),
  bank_account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id),
  cash_account_id uuid REFERENCES public.chart_of_accounts (id),
  advances_account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id),
  fx_gain_account_id uuid REFERENCES public.chart_of_accounts (id),
  fx_loss_account_id uuid REFERENCES public.chart_of_accounts (id),
  opening_equity_account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id),
  supplier_sst_no text,
  supplier_msic text,
  supplier_activity text,
  supplier_phone text,
  supplier_email text,
  supplier_address_line1 text,
  supplier_city text,
  supplier_state text,
  supplier_postcode text,
  supplier_country text NOT NULL DEFAULT 'MYS'
);

CREATE TABLE public.customers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  customer_code text NOT NULL,
  name text NOT NULL,
  customer_type text NOT NULL CHECK (customer_type IN ('individual', 'business')),
  residency text NOT NULL DEFAULT 'local' CHECK (residency IN ('local', 'foreign')),
  registration_no text,
  tin text,
  sst_registration_no text,
  email text,
  phone text,
  currency char(3) NOT NULL DEFAULT 'MYR',
  payment_term_id uuid REFERENCES public.payment_terms (id),
  tax_code_id uuid REFERENCES public.tax_codes (id),
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'suspended', 'inactive')),
  created_by uuid REFERENCES public.profiles (id),
  updated_by uuid REFERENCES public.profiles (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, customer_code)
);

CREATE TABLE public.customer_contacts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  customer_id uuid NOT NULL REFERENCES public.customers (id),
  name text NOT NULL,
  email text,
  phone text,
  is_primary boolean NOT NULL DEFAULT false
);

CREATE TABLE public.customer_addresses (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  customer_id uuid NOT NULL REFERENCES public.customers (id),
  address_type text NOT NULL CHECK (address_type IN ('billing', 'shipping')),
  line1 text NOT NULL,
  line2 text,
  city text,
  state text,
  postcode text,
  country text NOT NULL DEFAULT 'MY',
  UNIQUE (customer_id, address_type)
);

CREATE TABLE public.customer_payment_terms (
  customer_id uuid PRIMARY KEY REFERENCES public.customers (id),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  payment_term_id uuid REFERENCES public.payment_terms (id),
  days integer NOT NULL DEFAULT 0 CHECK (days >= 0)
);

CREATE TABLE public.customer_credit_limits (
  customer_id uuid PRIMARY KEY REFERENCES public.customers (id),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  credit_limit numeric(20,4) NOT NULL DEFAULT 0 CHECK (credit_limit >= 0)
);

CREATE TABLE public.customer_notes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  customer_id uuid NOT NULL REFERENCES public.customers (id),
  note text NOT NULL,
  created_by uuid REFERENCES public.profiles (id),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.sales_quotations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  customer_id uuid NOT NULL REFERENCES public.customers (id),
  quotation_number text NOT NULL,
  quotation_date date NOT NULL,
  expiry_date date NOT NULL,
  price_mode text NOT NULL DEFAULT 'exclusive' CHECK (price_mode IN ('exclusive', 'inclusive')),
  document_discount numeric(20,4) NOT NULL DEFAULT 0 CHECK (document_discount >= 0),
  subtotal numeric(20,4) NOT NULL DEFAULT 0,
  tax_total numeric(20,4) NOT NULL DEFAULT 0,
  total numeric(20,4) NOT NULL DEFAULT 0,
  terms text NOT NULL DEFAULT '',
  internal_notes text NOT NULL DEFAULT '',
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'sent', 'accepted', 'rejected', 'expired', 'cancelled')),
  revision integer NOT NULL DEFAULT 1,
  converted_order_id uuid,
  created_by uuid REFERENCES public.profiles (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, quotation_number)
);

CREATE TABLE public.sales_quotation_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  quotation_id uuid NOT NULL REFERENCES public.sales_quotations (id),
  line_number integer NOT NULL,
  description text NOT NULL,
  quantity numeric(20,4) NOT NULL CHECK (quantity > 0),
  unit_price numeric(20,4) NOT NULL CHECK (unit_price >= 0),
  discount_amount numeric(20,4) NOT NULL DEFAULT 0 CHECK (discount_amount >= 0),
  tax_code_id uuid REFERENCES public.tax_codes (id),
  tax_rate numeric(9,6) NOT NULL DEFAULT 0,
  line_net numeric(20,4) NOT NULL DEFAULT 0,
  tax_amount numeric(20,4) NOT NULL DEFAULT 0,
  line_total numeric(20,4) NOT NULL DEFAULT 0,
  UNIQUE (quotation_id, line_number)
);

CREATE TABLE public.sales_quotation_revisions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  quotation_id uuid NOT NULL REFERENCES public.sales_quotations (id),
  revision integer NOT NULL,
  snapshot jsonb NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.sales_orders (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  customer_id uuid NOT NULL REFERENCES public.customers (id),
  order_number text NOT NULL,
  order_date date NOT NULL,
  quotation_id uuid REFERENCES public.sales_quotations (id),
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'cancelled', 'closed')),
  created_by uuid REFERENCES public.profiles (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, order_number),
  UNIQUE (quotation_id)
);

CREATE TABLE public.sales_order_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  order_id uuid NOT NULL REFERENCES public.sales_orders (id),
  line_number integer NOT NULL,
  description text NOT NULL,
  quantity numeric(20,4) NOT NULL CHECK (quantity > 0),
  fulfilled_quantity numeric(20,4) NOT NULL DEFAULT 0 CHECK (fulfilled_quantity >= 0),
  invoiced_quantity numeric(20,4) NOT NULL DEFAULT 0 CHECK (invoiced_quantity >= 0),
  unit_price numeric(20,4) NOT NULL CHECK (unit_price >= 0),
  discount_amount numeric(20,4) NOT NULL DEFAULT 0,
  tax_code_id uuid REFERENCES public.tax_codes (id),
  UNIQUE (order_id, line_number),
  CHECK (fulfilled_quantity <= quantity),
  CHECK (invoiced_quantity <= quantity)
);

CREATE TABLE public.sales_invoices (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  customer_id uuid NOT NULL REFERENCES public.customers (id),
  sales_order_id uuid REFERENCES public.sales_orders (id),
  invoice_number text,
  invoice_date date NOT NULL,
  due_date date NOT NULL,
  currency char(3) NOT NULL DEFAULT 'MYR',
  exchange_rate numeric(20,8) NOT NULL DEFAULT 1 CHECK (exchange_rate > 0),
  price_mode text NOT NULL DEFAULT 'exclusive' CHECK (price_mode IN ('exclusive', 'inclusive')),
  document_discount numeric(20,4) NOT NULL DEFAULT 0 CHECK (document_discount >= 0),
  subtotal numeric(20,4) NOT NULL DEFAULT 0,
  tax_total numeric(20,4) NOT NULL DEFAULT 0,
  total numeric(20,4) NOT NULL DEFAULT 0,
  functional_total numeric(20,4) NOT NULL DEFAULT 0,
  outstanding_amount numeric(20,4) NOT NULL DEFAULT 0 CHECK (outstanding_amount >= 0),
  is_opening boolean NOT NULL DEFAULT false,
  status text NOT NULL DEFAULT 'draft' CHECK (status IN (
    'draft', 'approved', 'posted', 'partially_paid', 'paid', 'overdue', 'cancelled', 'credited'
  )),
  journal_id uuid REFERENCES public.journal_entries (id),
  myinvois_status text NOT NULL DEFAULT 'not_submitted'
    CHECK (myinvois_status IN ('not_submitted', 'queued', 'submitted', 'valid', 'invalid', 'cancelled', 'failed')),
  created_by uuid REFERENCES public.profiles (id),
  posted_by uuid REFERENCES public.profiles (id),
  posted_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, invoice_number)
);

CREATE TABLE public.sales_invoice_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  invoice_id uuid NOT NULL REFERENCES public.sales_invoices (id),
  sales_order_line_id uuid REFERENCES public.sales_order_lines (id),
  line_number integer NOT NULL,
  description text NOT NULL,
  quantity numeric(20,4) NOT NULL CHECK (quantity > 0),
  unit_price numeric(20,4) NOT NULL CHECK (unit_price >= 0),
  discount_amount numeric(20,4) NOT NULL DEFAULT 0 CHECK (discount_amount >= 0),
  tax_code_id uuid REFERENCES public.tax_codes (id),
  tax_rate numeric(9,6) NOT NULL DEFAULT 0,
  classification_code text,
  line_net numeric(20,4) NOT NULL DEFAULT 0,
  tax_amount numeric(20,4) NOT NULL DEFAULT 0,
  line_total numeric(20,4) NOT NULL DEFAULT 0,
  UNIQUE (invoice_id, line_number)
);

CREATE TABLE public.sales_invoice_adjustments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  invoice_id uuid NOT NULL REFERENCES public.sales_invoices (id),
  adjustment_type text NOT NULL CHECK (adjustment_type IN ('credit_note', 'debit_note', 'receipt', 'refund')),
  source_id uuid NOT NULL,
  amount numeric(20,4) NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.sales_invoice_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  invoice_id uuid NOT NULL REFERENCES public.sales_invoices (id),
  event_type text NOT NULL,
  detail jsonb,
  created_by uuid REFERENCES public.profiles (id),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.sales_credit_notes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  customer_id uuid NOT NULL REFERENCES public.customers (id),
  invoice_id uuid NOT NULL REFERENCES public.sales_invoices (id),
  credit_note_number text,
  credit_date date NOT NULL,
  total numeric(20,4) NOT NULL DEFAULT 0,
  tax_total numeric(20,4) NOT NULL DEFAULT 0,
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'posted', 'cancelled')),
  journal_id uuid REFERENCES public.journal_entries (id),
  created_by uuid REFERENCES public.profiles (id),
  UNIQUE (company_id, credit_note_number)
);

CREATE TABLE public.sales_credit_note_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  credit_note_id uuid NOT NULL REFERENCES public.sales_credit_notes (id),
  invoice_line_id uuid REFERENCES public.sales_invoice_lines (id),
  description text NOT NULL,
  quantity numeric(20,4) NOT NULL CHECK (quantity > 0),
  amount numeric(20,4) NOT NULL CHECK (amount > 0),
  tax_amount numeric(20,4) NOT NULL DEFAULT 0
);

CREATE TABLE public.sales_debit_notes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  customer_id uuid NOT NULL REFERENCES public.customers (id),
  invoice_id uuid REFERENCES public.sales_invoices (id),
  debit_note_number text,
  debit_date date NOT NULL,
  due_date date,
  total numeric(20,4) NOT NULL DEFAULT 0,
  tax_total numeric(20,4) NOT NULL DEFAULT 0,
  outstanding_amount numeric(20,4) NOT NULL DEFAULT 0 CHECK (outstanding_amount >= 0),
  exchange_rate numeric(20,8) NOT NULL DEFAULT 1 CHECK (exchange_rate > 0),
  currency char(3) NOT NULL DEFAULT 'MYR',
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'posted', 'cancelled')),
  journal_id uuid REFERENCES public.journal_entries (id),
  created_by uuid REFERENCES public.profiles (id),
  UNIQUE (company_id, debit_note_number)
);

CREATE TABLE public.sales_debit_note_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  debit_note_id uuid NOT NULL REFERENCES public.sales_debit_notes (id),
  description text NOT NULL,
  amount numeric(20,4) NOT NULL CHECK (amount > 0),
  tax_amount numeric(20,4) NOT NULL DEFAULT 0
);

CREATE TABLE public.customer_receipts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  customer_id uuid NOT NULL REFERENCES public.customers (id),
  receipt_number text,
  receipt_date date NOT NULL,
  method text NOT NULL CHECK (method IN ('cash', 'bank', 'online', 'cheque')),
  currency char(3) NOT NULL DEFAULT 'MYR',
  exchange_rate numeric(20,8) NOT NULL DEFAULT 1 CHECK (exchange_rate > 0),
  amount numeric(20,4) NOT NULL CHECK (amount > 0),
  functional_amount numeric(20,4) NOT NULL DEFAULT 0,
  unallocated_amount numeric(20,4) NOT NULL DEFAULT 0 CHECK (unallocated_amount >= 0),
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'posted', 'cancelled')),
  journal_id uuid REFERENCES public.journal_entries (id),
  created_by uuid REFERENCES public.profiles (id),
  UNIQUE (company_id, receipt_number)
);

CREATE TABLE public.customer_receipt_allocations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  receipt_id uuid NOT NULL REFERENCES public.customer_receipts (id),
  invoice_id uuid REFERENCES public.sales_invoices (id),
  debit_note_id uuid REFERENCES public.sales_debit_notes (id),
  amount numeric(20,4) NOT NULL CHECK (amount > 0),
  journal_id uuid REFERENCES public.journal_entries (id),
  status text NOT NULL DEFAULT 'posted' CHECK (status IN ('posted', 'unallocated')),
  created_at timestamptz NOT NULL DEFAULT now(),
  CHECK (
    (invoice_id IS NOT NULL AND debit_note_id IS NULL)
    OR (invoice_id IS NULL AND debit_note_id IS NOT NULL)
  )
);

CREATE TABLE public.customer_refunds (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  customer_id uuid NOT NULL REFERENCES public.customers (id),
  receipt_id uuid NOT NULL REFERENCES public.customer_receipts (id),
  refund_number text,
  refund_date date NOT NULL,
  amount numeric(20,4) NOT NULL CHECK (amount > 0),
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'posted', 'cancelled')),
  journal_id uuid REFERENCES public.journal_entries (id),
  UNIQUE (company_id, refund_number)
);

CREATE TABLE public.customer_refund_allocations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  refund_id uuid NOT NULL REFERENCES public.customer_refunds (id),
  receipt_id uuid NOT NULL REFERENCES public.customer_receipts (id),
  amount numeric(20,4) NOT NULL CHECK (amount > 0)
);

CREATE TABLE public.customer_opening_batches (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  fiscal_year_id uuid NOT NULL REFERENCES public.fiscal_years (id),
  opening_date date NOT NULL,
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'posted')),
  journal_id uuid REFERENCES public.journal_entries (id),
  source_reference text NOT NULL,
  UNIQUE (company_id, fiscal_year_id)
);

CREATE TABLE public.customer_opening_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  batch_id uuid NOT NULL REFERENCES public.customer_opening_batches (id),
  customer_id uuid NOT NULL REFERENCES public.customers (id),
  invoice_reference text,
  invoice_date date,
  due_date date,
  currency char(3) NOT NULL DEFAULT 'MYR',
  exchange_rate numeric(20,8) NOT NULL DEFAULT 1 CHECK (exchange_rate > 0),
  amount numeric(20,4) NOT NULL CHECK (amount > 0),
  invoice_id uuid REFERENCES public.sales_invoices (id)
);

CREATE TABLE public.ar_myinvois_submissions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  source_type text NOT NULL CHECK (source_type IN ('sales_invoice', 'sales_credit_note', 'sales_debit_note')),
  source_id uuid NOT NULL,
  environment text NOT NULL CHECK (environment IN ('sandbox', 'production')),
  status text NOT NULL DEFAULT 'queued' CHECK (status IN ('queued', 'submitted', 'valid', 'invalid', 'cancelled', 'failed')),
  submission_uid text,
  lhdn_uuid text,
  long_id text,
  validation_url text,
  attempt_count integer NOT NULL DEFAULT 0,
  last_error text,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, source_type, source_id, environment)
);

CREATE TABLE public.ar_myinvois_attempts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  submission_id uuid NOT NULL REFERENCES public.ar_myinvois_submissions (id),
  attempt_number integer NOT NULL CHECK (attempt_number >= 1),
  request_payload jsonb,
  response_payload jsonb,
  response_status integer,
  error_message text,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX customers_company_idx ON public.customers (company_id, customer_code);
CREATE INDEX sales_invoices_customer_idx ON public.sales_invoices (company_id, customer_id, status, due_date);
CREATE INDEX sales_invoices_outstanding_idx ON public.sales_invoices (company_id, status, due_date)
  WHERE outstanding_amount > 0;
CREATE INDEX customer_receipts_customer_idx ON public.customer_receipts (company_id, customer_id, status);
CREATE INDEX receipt_allocations_invoice_idx ON public.customer_receipt_allocations (invoice_id, status);
CREATE INDEX journal_entries_source_idx ON public.journal_entries (company_id, source_type, source_id);

INSERT INTO public.schema_migrations (version)
VALUES ('202612230009_phase2_ar_schema')
ON CONFLICT (version) DO NOTHING;
