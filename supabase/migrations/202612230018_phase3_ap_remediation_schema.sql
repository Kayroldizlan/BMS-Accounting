-- Phase 3 AP remediation schema.
-- Migrations 202612230001 through 202612230017 are not modified.

INSERT INTO public.permissions (code, description) VALUES
  ('ap.credit.override', 'Override a supplier credit limit with an audited reason'),
  ('ap.adjustment.reverse', 'Reverse supplier credit notes and debit notes'),
  ('ap.opening_balance.reverse', 'Reverse supplier opening balances'),
  ('ap.po.submit', 'Submit purchase orders')
ON CONFLICT (code) DO NOTHING;

INSERT INTO public.role_permissions (role_code, permission_code)
SELECT r.role_code, p.code
FROM public.permissions p
CROSS JOIN (VALUES ('owner'), ('admin')) AS r(role_code)
WHERE p.code IN (
  'ap.credit.override', 'ap.adjustment.reverse', 'ap.opening_balance.reverse', 'ap.po.submit'
)
ON CONFLICT DO NOTHING;

INSERT INTO public.role_permissions (role_code, permission_code) VALUES
  ('accountant', 'ap.adjustment.reverse'),
  ('accountant', 'ap.opening_balance.reverse'),
  ('accountant', 'ap.po.submit')
ON CONFLICT DO NOTHING;

ALTER TABLE public.purchase_requisitions DROP CONSTRAINT IF EXISTS purchase_requisitions_status_check;
ALTER TABLE public.purchase_requisitions
  ADD CONSTRAINT purchase_requisitions_status_check
  CHECK (status IN (
    'draft', 'submitted', 'pending_approval', 'approved', 'rejected', 'cancelled',
    'partially_converted', 'converted_to_po'
  ));

ALTER TABLE public.supplier_bills DROP CONSTRAINT IF EXISTS supplier_bills_status_check;
ALTER TABLE public.supplier_bills
  ADD CONSTRAINT supplier_bills_status_check
  CHECK (status IN (
    'draft', 'submitted', 'pending_approval', 'approved', 'posted',
    'partially_paid', 'paid', 'overdue', 'voided', 'reversed'
  ));

ALTER TABLE public.supplier_bills
  ADD COLUMN IF NOT EXISTS reversal_journal_id uuid REFERENCES public.journal_entries (id),
  ADD COLUMN IF NOT EXISTS reversal_idempotency_key text,
  ADD COLUMN IF NOT EXISTS reversed_at timestamptz;

CREATE UNIQUE INDEX IF NOT EXISTS supplier_bills_reversal_key_uidx
  ON public.supplier_bills (company_id, reversal_idempotency_key)
  WHERE reversal_idempotency_key IS NOT NULL;

ALTER TABLE public.supplier_adjustments
  ADD COLUMN IF NOT EXISTS price_mode text NOT NULL DEFAULT 'exclusive',
  ADD COLUMN IF NOT EXISTS subtotal numeric(20,4) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS reversal_journal_id uuid REFERENCES public.journal_entries (id),
  ADD COLUMN IF NOT EXISTS reversal_idempotency_key text,
  ADD COLUMN IF NOT EXISTS reversed_at timestamptz;

ALTER TABLE public.supplier_adjustments DROP CONSTRAINT IF EXISTS supplier_adjustments_price_mode_check;
ALTER TABLE public.supplier_adjustments
  ADD CONSTRAINT supplier_adjustments_price_mode_check
  CHECK (price_mode IN ('exclusive', 'inclusive'));

CREATE UNIQUE INDEX IF NOT EXISTS supplier_adjustments_reversal_key_uidx
  ON public.supplier_adjustments (company_id, reversal_idempotency_key)
  WHERE reversal_idempotency_key IS NOT NULL;

ALTER TABLE public.supplier_adjustment_lines
  ADD COLUMN IF NOT EXISTS tax_code_id uuid REFERENCES public.tax_codes (id),
  ADD COLUMN IF NOT EXISTS line_net numeric(20,4) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS line_gross numeric(20,4) NOT NULL DEFAULT 0;

UPDATE public.supplier_adjustment_lines
SET line_net = amount - tax_amount,
    line_gross = amount
WHERE line_gross = 0;

UPDATE public.supplier_adjustments
SET subtotal = total - tax_total
WHERE subtotal = 0;

ALTER TABLE public.supplier_opening_batches DROP CONSTRAINT IF EXISTS supplier_opening_batches_status_check;
ALTER TABLE public.supplier_opening_batches
  ADD CONSTRAINT supplier_opening_batches_status_check
  CHECK (status IN ('draft', 'posted', 'reversed'));

ALTER TABLE public.supplier_opening_batches
  ADD COLUMN IF NOT EXISTS reversal_journal_id uuid REFERENCES public.journal_entries (id);

ALTER TABLE public.supplier_payment_allocations
  ADD COLUMN IF NOT EXISTS allocated_on date,
  ADD COLUMN IF NOT EXISTS unallocated_at timestamptz;

UPDATE public.supplier_payment_allocations a
SET allocated_on = p.payment_date
FROM public.supplier_payments p
WHERE p.id = a.payment_id AND a.allocated_on IS NULL;

CREATE TABLE public.supplier_credit_allocations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  credit_note_id uuid NOT NULL REFERENCES public.supplier_adjustments (id),
  bill_id uuid NOT NULL REFERENCES public.supplier_bills (id),
  amount numeric(20,4) NOT NULL CHECK (amount > 0),
  allocated_on date NOT NULL,
  status text NOT NULL DEFAULT 'posted' CHECK (status IN ('posted', 'reversed')),
  idempotency_key text,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, idempotency_key)
);

CREATE TABLE public.purchase_requisition_conversions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  requisition_id uuid NOT NULL REFERENCES public.purchase_requisitions (id),
  purchase_order_id uuid NOT NULL REFERENCES public.purchase_orders (id),
  idempotency_key text,
  request_hash text NOT NULL,
  created_by uuid REFERENCES public.profiles (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, idempotency_key)
);

CREATE INDEX supplier_credit_allocations_note_idx
  ON public.supplier_credit_allocations (credit_note_id, status);
CREATE INDEX purchase_requisition_conversions_req_idx
  ON public.purchase_requisition_conversions (requisition_id);

INSERT INTO public.schema_migrations (version)
VALUES ('202612230018_phase3_ap_remediation_schema')
ON CONFLICT (version) DO NOTHING;
