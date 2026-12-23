-- Phase 3 Accounts Payable schema.
-- Migrations 202612230001 through 202612230014 are not modified.

ALTER TABLE public.journal_entries DROP CONSTRAINT IF EXISTS journal_entries_source_type_check;
ALTER TABLE public.journal_entries
  ADD CONSTRAINT journal_entries_source_type_check
  CHECK (source_type IN (
    'manual', 'opening_balance', 'reversal',
    'sales_invoice', 'sales_credit_note', 'sales_debit_note',
    'customer_receipt', 'customer_refund', 'ar_opening_balance',
    'supplier_bill', 'supplier_credit_note', 'supplier_debit_note',
    'supplier_payment', 'supplier_payment_allocation', 'ap_opening_balance'
  ));

INSERT INTO public.permissions (code, description) VALUES
  ('ap.supplier.read', 'View suppliers'),
  ('ap.supplier.create', 'Create suppliers'),
  ('ap.supplier.update', 'Update suppliers'),
  ('ap.supplier.deactivate', 'Deactivate or reactivate suppliers'),
  ('ap.opening_balance.create', 'Import supplier opening balances'),
  ('ap.opening_balance.post', 'Post supplier opening balances'),
  ('ap.requisition.create', 'Create purchase requisitions'),
  ('ap.requisition.submit', 'Submit purchase requisitions'),
  ('ap.requisition.approve', 'Approve purchase requisitions'),
  ('ap.po.create', 'Create purchase orders'),
  ('ap.po.approve', 'Approve purchase orders'),
  ('ap.po.cancel', 'Cancel purchase orders'),
  ('ap.grn.create', 'Create goods received notes'),
  ('ap.grn.post', 'Post goods received notes'),
  ('ap.grn.reverse', 'Reverse goods received notes'),
  ('ap.grn.over_receive', 'Receive more than the remaining purchase order quantity'),
  ('ap.bill.create', 'Create supplier bills'),
  ('ap.bill.submit', 'Submit supplier bills'),
  ('ap.bill.approve', 'Approve supplier bills'),
  ('ap.bill.post', 'Post supplier bills'),
  ('ap.bill.reverse', 'Reverse supplier bills'),
  ('ap.adjustment.create', 'Create supplier adjustments'),
  ('ap.adjustment.post', 'Post supplier adjustments'),
  ('ap.payment.create', 'Create supplier payments'),
  ('ap.payment.approve', 'Approve supplier payments'),
  ('ap.payment.post', 'Post supplier payments'),
  ('ap.payment.reverse', 'Reverse supplier payments'),
  ('ap.payment.allocate', 'Allocate and unallocate supplier payments'),
  ('ap.report.read', 'Read supplier statements and AP aging'),
  ('ap.bank_details.read', 'Read supplier bank details'),
  ('ap.bank_details.update', 'Update supplier bank details'),
  ('ap.settings.manage', 'Configure AP account mappings and approval thresholds')
ON CONFLICT (code) DO NOTHING;

INSERT INTO public.role_permissions (role_code, permission_code)
SELECT r.role_code, p.code
FROM public.permissions p
CROSS JOIN (VALUES ('owner'), ('admin')) AS r(role_code)
WHERE p.code LIKE 'ap.%'
ON CONFLICT DO NOTHING;

INSERT INTO public.role_permissions (role_code, permission_code)
SELECT 'accountant', code FROM public.permissions
WHERE code LIKE 'ap.%' AND code NOT IN ('ap.bank_details.update', 'ap.settings.manage', 'ap.grn.over_receive')
ON CONFLICT DO NOTHING;

INSERT INTO public.role_permissions (role_code, permission_code) VALUES
  ('bookkeeper', 'ap.supplier.read'),
  ('bookkeeper', 'ap.supplier.create'),
  ('bookkeeper', 'ap.requisition.create'),
  ('bookkeeper', 'ap.requisition.submit'),
  ('bookkeeper', 'ap.po.create'),
  ('bookkeeper', 'ap.grn.create'),
  ('bookkeeper', 'ap.bill.create'),
  ('bookkeeper', 'ap.payment.create'),
  ('bookkeeper', 'ap.report.read'),
  ('auditor', 'ap.supplier.read'),
  ('auditor', 'ap.report.read'),
  ('viewer', 'ap.report.read')
ON CONFLICT DO NOTHING;

CREATE TABLE public.ap_settings (
  company_id uuid PRIMARY KEY REFERENCES public.companies (id),
  payable_account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id),
  advances_account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id),
  input_tax_account_id uuid REFERENCES public.chart_of_accounts (id),
  bank_account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id),
  cash_account_id uuid REFERENCES public.chart_of_accounts (id),
  fx_gain_account_id uuid REFERENCES public.chart_of_accounts (id),
  fx_loss_account_id uuid REFERENCES public.chart_of_accounts (id),
  opening_equity_account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id),
  functional_currency text NOT NULL DEFAULT 'MYR' CHECK (functional_currency = 'MYR')
);

CREATE TABLE public.ap_approval_rules (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  document_type text NOT NULL CHECK (document_type IN ('purchase_requisition', 'purchase_order', 'supplier_bill', 'supplier_payment')),
  threshold_amount numeric(20,4) NOT NULL CHECK (threshold_amount >= 0),
  UNIQUE (company_id, document_type)
);

CREATE TABLE public.suppliers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  supplier_code text NOT NULL,
  registered_name text NOT NULL,
  trading_name text,
  registration_no text,
  tin text,
  sst_registration_no text,
  msic_code text,
  email text,
  phone text,
  country text NOT NULL DEFAULT 'MYS',
  currency text NOT NULL DEFAULT 'MYR',
  payment_term_days integer NOT NULL DEFAULT 0 CHECK (payment_term_days >= 0),
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'inactive')),
  notes text,
  created_by uuid REFERENCES public.profiles (id),
  updated_by uuid REFERENCES public.profiles (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, supplier_code)
);

CREATE TABLE public.supplier_contacts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  supplier_id uuid NOT NULL REFERENCES public.suppliers (id),
  name text NOT NULL,
  email text,
  phone text,
  is_primary boolean NOT NULL DEFAULT false
);

CREATE TABLE public.supplier_addresses (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  supplier_id uuid NOT NULL REFERENCES public.suppliers (id),
  address_type text NOT NULL CHECK (address_type IN ('billing', 'shipping')),
  line1 text NOT NULL,
  line2 text,
  city text,
  state text,
  postcode text,
  country text NOT NULL DEFAULT 'MYS',
  UNIQUE (supplier_id, address_type)
);

CREATE TABLE public.supplier_credit_limits (
  supplier_id uuid PRIMARY KEY REFERENCES public.suppliers (id),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  credit_limit numeric(20,4) CHECK (credit_limit IS NULL OR credit_limit >= 0)
);

CREATE TABLE public.supplier_credit_limit_history (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  supplier_id uuid NOT NULL REFERENCES public.suppliers (id),
  previous_limit numeric(20,4),
  new_limit numeric(20,4),
  changed_by uuid REFERENCES public.profiles (id),
  changed_at timestamptz NOT NULL DEFAULT now(),
  change_source text NOT NULL DEFAULT 'supplier.update'
);

CREATE TABLE public.supplier_bank_accounts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  supplier_id uuid NOT NULL REFERENCES public.suppliers (id),
  bank_name text NOT NULL,
  account_name text NOT NULL,
  account_number text NOT NULL,
  swift_code text,
  is_primary boolean NOT NULL DEFAULT true,
  UNIQUE (supplier_id, account_number)
);

CREATE TABLE public.purchase_requisitions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  requisition_number text,
  requester_id uuid NOT NULL REFERENCES public.profiles (id),
  department text,
  requested_date date NOT NULL,
  required_date date,
  description text,
  cost_centre text,
  estimated_amount numeric(20,4) NOT NULL DEFAULT 0,
  status text NOT NULL DEFAULT 'draft' CHECK (status IN (
    'draft', 'submitted', 'pending_approval', 'approved', 'rejected', 'cancelled', 'converted_to_po'
  )),
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.purchase_requisition_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  requisition_id uuid NOT NULL REFERENCES public.purchase_requisitions (id),
  line_number integer NOT NULL,
  description text NOT NULL,
  quantity numeric(20,4) NOT NULL CHECK (quantity > 0),
  unit_of_measure text NOT NULL DEFAULT 'unit',
  estimated_unit_price numeric(20,4) NOT NULL CHECK (estimated_unit_price >= 0),
  estimated_amount numeric(20,4) NOT NULL,
  converted_quantity numeric(20,4) NOT NULL DEFAULT 0 CHECK (converted_quantity >= 0),
  UNIQUE (requisition_id, line_number)
);

CREATE TABLE public.purchase_requisition_approvals (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  requisition_id uuid NOT NULL REFERENCES public.purchase_requisitions (id),
  decision text NOT NULL CHECK (decision IN ('approved', 'rejected')),
  reason text,
  decided_by uuid REFERENCES public.profiles (id),
  decided_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.purchase_orders (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  supplier_id uuid NOT NULL REFERENCES public.suppliers (id),
  requisition_id uuid REFERENCES public.purchase_requisitions (id),
  po_number text,
  order_date date NOT NULL,
  expected_delivery_date date,
  currency text NOT NULL DEFAULT 'MYR',
  exchange_rate numeric(20,8) NOT NULL DEFAULT 1 CHECK (exchange_rate > 0),
  payment_term_days integer NOT NULL DEFAULT 0,
  delivery_address text,
  description text,
  subtotal numeric(20,4) NOT NULL DEFAULT 0,
  discount_total numeric(20,4) NOT NULL DEFAULT 0,
  tax_total numeric(20,4) NOT NULL DEFAULT 0,
  total numeric(20,4) NOT NULL DEFAULT 0,
  status text NOT NULL DEFAULT 'draft' CHECK (status IN (
    'draft', 'submitted', 'pending_approval', 'approved', 'sent',
    'partially_received', 'fully_received', 'partially_invoiced', 'fully_invoiced',
    'closed', 'cancelled'
  )),
  notes text,
  created_by uuid REFERENCES public.profiles (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, po_number)
);

CREATE TABLE public.purchase_order_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  purchase_order_id uuid NOT NULL REFERENCES public.purchase_orders (id),
  requisition_line_id uuid REFERENCES public.purchase_requisition_lines (id),
  line_number integer NOT NULL,
  description text NOT NULL,
  quantity numeric(20,4) NOT NULL CHECK (quantity > 0),
  unit_price numeric(20,4) NOT NULL CHECK (unit_price >= 0),
  discount_amount numeric(20,4) NOT NULL DEFAULT 0 CHECK (discount_amount >= 0),
  tax_code_id uuid REFERENCES public.tax_codes (id),
  received_quantity numeric(20,4) NOT NULL DEFAULT 0 CHECK (received_quantity >= 0),
  invoiced_quantity numeric(20,4) NOT NULL DEFAULT 0 CHECK (invoiced_quantity >= 0),
  cancelled_quantity numeric(20,4) NOT NULL DEFAULT 0 CHECK (cancelled_quantity >= 0),
  UNIQUE (purchase_order_id, line_number)
);

CREATE TABLE public.purchase_order_approvals (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  purchase_order_id uuid NOT NULL REFERENCES public.purchase_orders (id),
  decision text NOT NULL CHECK (decision IN ('approved', 'rejected')),
  reason text,
  decided_by uuid REFERENCES public.profiles (id),
  decided_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.goods_received_notes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  purchase_order_id uuid NOT NULL REFERENCES public.purchase_orders (id),
  supplier_id uuid NOT NULL REFERENCES public.suppliers (id),
  grn_number text,
  receipt_date date NOT NULL,
  location_reference text,
  delivery_order_reference text,
  received_by uuid REFERENCES public.profiles (id),
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'posted', 'reversed')),
  idempotency_key text,
  request_hash text,
  notes text,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, grn_number),
  UNIQUE (company_id, idempotency_key)
);

CREATE TABLE public.goods_received_note_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  grn_id uuid NOT NULL REFERENCES public.goods_received_notes (id),
  purchase_order_line_id uuid NOT NULL REFERENCES public.purchase_order_lines (id),
  ordered_quantity numeric(20,4) NOT NULL,
  previously_received_quantity numeric(20,4) NOT NULL,
  received_quantity numeric(20,4) NOT NULL CHECK (received_quantity >= 0),
  accepted_quantity numeric(20,4) NOT NULL CHECK (accepted_quantity >= 0),
  rejected_quantity numeric(20,4) NOT NULL DEFAULT 0 CHECK (rejected_quantity >= 0),
  rejection_reason text,
  CHECK (accepted_quantity + rejected_quantity = received_quantity)
);

CREATE TABLE public.supplier_bills (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  supplier_id uuid NOT NULL REFERENCES public.suppliers (id),
  bill_number text,
  supplier_invoice_number text NOT NULL,
  supplier_invoice_date date NOT NULL,
  received_date date NOT NULL,
  due_date date NOT NULL,
  purchase_order_id uuid REFERENCES public.purchase_orders (id),
  grn_id uuid REFERENCES public.goods_received_notes (id),
  currency text NOT NULL DEFAULT 'MYR',
  exchange_rate numeric(20,8) NOT NULL DEFAULT 1 CHECK (exchange_rate > 0),
  price_mode text NOT NULL DEFAULT 'exclusive' CHECK (price_mode IN ('exclusive', 'inclusive')),
  document_discount numeric(20,4) NOT NULL DEFAULT 0 CHECK (document_discount >= 0),
  subtotal numeric(20,4) NOT NULL DEFAULT 0,
  tax_total numeric(20,4) NOT NULL DEFAULT 0,
  total numeric(20,4) NOT NULL DEFAULT 0,
  functional_total numeric(20,4) NOT NULL DEFAULT 0,
  outstanding_amount numeric(20,4) NOT NULL DEFAULT 0,
  status text NOT NULL DEFAULT 'draft' CHECK (status IN (
    'draft', 'submitted', 'pending_approval', 'approved', 'posted',
    'partially_paid', 'paid', 'overdue', 'voided'
  )),
  is_opening boolean NOT NULL DEFAULT false,
  duplicate_override boolean NOT NULL DEFAULT false,
  duplicate_override_reason text,
  journal_id uuid REFERENCES public.journal_entries (id),
  idempotency_key text,
  request_hash text,
  notes text,
  created_by uuid REFERENCES public.profiles (id),
  posted_by uuid REFERENCES public.profiles (id),
  posted_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, bill_number),
  UNIQUE (company_id, idempotency_key)
);

CREATE UNIQUE INDEX supplier_bills_invoice_uidx
  ON public.supplier_bills (company_id, supplier_id, supplier_invoice_number)
  WHERE duplicate_override = false AND status IN ('posted', 'partially_paid', 'paid', 'overdue');

CREATE TABLE public.supplier_bill_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  bill_id uuid NOT NULL REFERENCES public.supplier_bills (id),
  purchase_order_line_id uuid REFERENCES public.purchase_order_lines (id),
  line_number integer NOT NULL,
  description text NOT NULL,
  quantity numeric(20,4) NOT NULL CHECK (quantity > 0),
  unit_price numeric(20,4) NOT NULL CHECK (unit_price >= 0),
  discount_amount numeric(20,4) NOT NULL DEFAULT 0,
  tax_code_id uuid REFERENCES public.tax_codes (id),
  expense_account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id),
  cost_centre text,
  line_net numeric(20,4) NOT NULL DEFAULT 0,
  tax_amount numeric(20,4) NOT NULL DEFAULT 0,
  line_total numeric(20,4) NOT NULL DEFAULT 0,
  UNIQUE (bill_id, line_number)
);

CREATE TABLE public.supplier_adjustments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  supplier_id uuid NOT NULL REFERENCES public.suppliers (id),
  bill_id uuid REFERENCES public.supplier_bills (id),
  adjustment_type text NOT NULL CHECK (adjustment_type IN ('supplier_credit_note', 'supplier_debit_note')),
  adjustment_number text,
  adjustment_date date NOT NULL,
  currency text NOT NULL DEFAULT 'MYR',
  exchange_rate numeric(20,8) NOT NULL DEFAULT 1 CHECK (exchange_rate > 0),
  total numeric(20,4) NOT NULL DEFAULT 0,
  tax_total numeric(20,4) NOT NULL DEFAULT 0,
  outstanding_amount numeric(20,4) NOT NULL DEFAULT 0,
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'posted', 'reversed')),
  journal_id uuid REFERENCES public.journal_entries (id),
  idempotency_key text,
  request_hash text,
  created_by uuid REFERENCES public.profiles (id),
  UNIQUE (company_id, adjustment_number),
  UNIQUE (company_id, idempotency_key)
);

CREATE TABLE public.supplier_adjustment_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  adjustment_id uuid NOT NULL REFERENCES public.supplier_adjustments (id),
  description text NOT NULL,
  amount numeric(20,4) NOT NULL CHECK (amount > 0),
  tax_amount numeric(20,4) NOT NULL DEFAULT 0 CHECK (tax_amount >= 0),
  expense_account_id uuid NOT NULL REFERENCES public.chart_of_accounts (id)
);

CREATE TABLE public.supplier_payments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  supplier_id uuid NOT NULL REFERENCES public.suppliers (id),
  payment_number text,
  payment_date date NOT NULL,
  method text NOT NULL CHECK (method IN ('bank_transfer', 'cheque', 'cash', 'online_transfer', 'other')),
  bank_account_id uuid REFERENCES public.chart_of_accounts (id),
  reference_number text,
  currency text NOT NULL DEFAULT 'MYR',
  exchange_rate numeric(20,8) NOT NULL DEFAULT 1 CHECK (exchange_rate > 0),
  amount numeric(20,4) NOT NULL CHECK (amount > 0),
  functional_amount numeric(20,4) NOT NULL DEFAULT 0,
  unallocated_amount numeric(20,4) NOT NULL DEFAULT 0,
  description text,
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'submitted', 'approved', 'posted', 'voided', 'reversed')),
  journal_id uuid REFERENCES public.journal_entries (id),
  idempotency_key text,
  request_hash text,
  created_by uuid REFERENCES public.profiles (id),
  UNIQUE (company_id, payment_number),
  UNIQUE (company_id, idempotency_key)
);

CREATE TABLE public.supplier_payment_allocations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  payment_id uuid NOT NULL REFERENCES public.supplier_payments (id),
  bill_id uuid REFERENCES public.supplier_bills (id),
  adjustment_id uuid REFERENCES public.supplier_adjustments (id),
  amount numeric(20,4) NOT NULL CHECK (amount > 0),
  journal_id uuid REFERENCES public.journal_entries (id),
  status text NOT NULL DEFAULT 'posted' CHECK (status IN ('posted', 'unallocated')),
  idempotency_key text,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, idempotency_key),
  CHECK (
    (bill_id IS NOT NULL AND adjustment_id IS NULL)
    OR (bill_id IS NULL AND adjustment_id IS NOT NULL)
  )
);

CREATE TABLE public.supplier_opening_batches (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  fiscal_year_id uuid NOT NULL REFERENCES public.fiscal_years (id),
  opening_date date NOT NULL,
  source_reference text NOT NULL,
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'posted')),
  journal_id uuid REFERENCES public.journal_entries (id),
  UNIQUE (company_id, fiscal_year_id)
);

CREATE TABLE public.supplier_opening_items (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  batch_id uuid NOT NULL REFERENCES public.supplier_opening_batches (id),
  supplier_id uuid NOT NULL REFERENCES public.suppliers (id),
  document_reference text,
  document_date date,
  due_date date,
  currency text NOT NULL DEFAULT 'MYR',
  exchange_rate numeric(20,8) NOT NULL DEFAULT 1 CHECK (exchange_rate > 0),
  amount numeric(20,4) NOT NULL CHECK (amount > 0),
  bill_id uuid REFERENCES public.supplier_bills (id)
);

CREATE INDEX suppliers_company_idx ON public.suppliers (company_id, status);
CREATE INDEX supplier_bills_supplier_idx ON public.supplier_bills (company_id, supplier_id, status);
CREATE INDEX supplier_payments_supplier_idx ON public.supplier_payments (company_id, supplier_id, status);
CREATE INDEX purchase_orders_supplier_idx ON public.purchase_orders (company_id, supplier_id, status);

INSERT INTO public.schema_migrations (version)
VALUES ('202612230015_phase3_ap_schema')
ON CONFLICT (version) DO NOTHING;
