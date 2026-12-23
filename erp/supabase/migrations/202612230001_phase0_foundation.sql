-- Phase 0 foundation: tenancy, identity, permissions, audit, MyInvois outbox.
-- Monetary columns introduced in later phases must use NUMERIC. This migration
-- creates no posted financial records and seeds no sample companies.

CREATE EXTENSION IF NOT EXISTS pgcrypto;

CREATE TABLE IF NOT EXISTS public.schema_migrations (
  version text PRIMARY KEY,
  applied_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.profiles (
  id uuid PRIMARY KEY REFERENCES auth.users (id) ON DELETE CASCADE,
  full_name text NOT NULL DEFAULT '',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.companies (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  legal_name text NOT NULL CHECK (char_length(trim(legal_name)) > 0),
  registration_no text,
  tin text,
  base_currency char(3) NOT NULL DEFAULT 'MYR' CHECK (base_currency = 'MYR'),
  fiscal_year_start_month smallint NOT NULL DEFAULT 4 CHECK (fiscal_year_start_month = 4),
  fiscal_year_start_day smallint NOT NULL DEFAULT 1 CHECK (fiscal_year_start_day = 1),
  timezone text NOT NULL DEFAULT 'Asia/Kuala_Lumpur' CHECK (timezone = 'Asia/Kuala_Lumpur'),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.branches (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  code text NOT NULL CHECK (char_length(trim(code)) > 0),
  name text NOT NULL CHECK (char_length(trim(name)) > 0),
  is_head_office boolean NOT NULL DEFAULT false,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, code)
);

CREATE UNIQUE INDEX branches_one_head_office
  ON public.branches (company_id)
  WHERE is_head_office;

CREATE TABLE public.permissions (
  code text PRIMARY KEY,
  description text NOT NULL
);

CREATE TABLE public.roles (
  code text PRIMARY KEY,
  name text NOT NULL,
  description text NOT NULL
);

CREATE TABLE public.role_permissions (
  role_code text NOT NULL REFERENCES public.roles (code),
  permission_code text NOT NULL REFERENCES public.permissions (code),
  PRIMARY KEY (role_code, permission_code)
);

CREATE TABLE public.memberships (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  user_id uuid NOT NULL REFERENCES public.profiles (id),
  role_code text NOT NULL REFERENCES public.roles (code),
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'invited', 'suspended')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, user_id)
);

CREATE TABLE public.membership_branches (
  membership_id uuid NOT NULL REFERENCES public.memberships (id) ON DELETE CASCADE,
  branch_id uuid NOT NULL REFERENCES public.branches (id),
  PRIMARY KEY (membership_id, branch_id)
);

CREATE TABLE public.company_settings (
  company_id uuid PRIMARY KEY REFERENCES public.companies (id),
  myinvois_environment text NOT NULL DEFAULT 'sandbox'
    CHECK (myinvois_environment IN ('sandbox', 'production')),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- Ciphertext only. Plaintext client secrets never land in this table.
CREATE TABLE public.integration_credentials (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  provider text NOT NULL DEFAULT 'myinvois' CHECK (provider = 'myinvois'),
  environment text NOT NULL CHECK (environment IN ('sandbox', 'production')),
  client_id_ciphertext text NOT NULL,
  client_secret_ciphertext text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, provider, environment)
);

CREATE TABLE public.audit_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid REFERENCES public.companies (id),
  actor_user_id uuid REFERENCES public.profiles (id),
  action text NOT NULL,
  entity_type text NOT NULL,
  entity_id text,
  before_state jsonb,
  after_state jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX audit_events_company_created_idx
  ON public.audit_events (company_id, created_at DESC);

-- Company-scoped document references for later posting modules.
CREATE TABLE public.document_sequences (
  company_id uuid NOT NULL REFERENCES public.companies (id),
  sequence_key text NOT NULL,
  next_value bigint NOT NULL DEFAULT 1 CHECK (next_value >= 1),
  PRIMARY KEY (company_id, sequence_key)
);

-- Accounting period locks are enforced from Phase 1. The table is created now
-- so later posting cannot invent a second calendar.
CREATE TABLE public.accounting_periods (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  fiscal_year_label text NOT NULL,
  period_number smallint NOT NULL CHECK (period_number BETWEEN 1 AND 12),
  starts_on date NOT NULL,
  ends_on date NOT NULL,
  status text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'locked')),
  locked_at timestamptz,
  locked_by uuid REFERENCES public.profiles (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, fiscal_year_label, period_number),
  CHECK (starts_on <= ends_on),
  CHECK (
    (status = 'open' AND locked_at IS NULL AND locked_by IS NULL)
    OR (status = 'locked' AND locked_at IS NOT NULL AND locked_by IS NOT NULL)
  )
);

CREATE TABLE public.myinvois_outbox (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  environment text NOT NULL CHECK (environment IN ('sandbox', 'production')),
  operation text NOT NULL CHECK (operation IN (
    'login',
    'validate_tin',
    'search_tin',
    'submit_documents',
    'get_submission',
    'get_document',
    'get_document_details',
    'cancel_document',
    'reject_document'
  )),
  idempotency_key text NOT NULL,
  payload jsonb NOT NULL,
  status text NOT NULL DEFAULT 'pending'
    CHECK (status IN ('pending', 'processing', 'succeeded', 'failed', 'dead')),
  attempt_count integer NOT NULL DEFAULT 0 CHECK (attempt_count >= 0),
  next_attempt_at timestamptz NOT NULL DEFAULT now(),
  last_error text,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, idempotency_key)
);

CREATE INDEX myinvois_outbox_claim_idx
  ON public.myinvois_outbox (status, next_attempt_at)
  WHERE status IN ('pending', 'failed');

-- Original request and response are retained for audit. Rows are immutable.
CREATE TABLE public.myinvois_exchanges (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  outbox_id uuid REFERENCES public.myinvois_outbox (id),
  environment text NOT NULL CHECK (environment IN ('sandbox', 'production')),
  operation text NOT NULL,
  request_method text NOT NULL,
  request_url text NOT NULL,
  request_headers jsonb NOT NULL,
  request_body jsonb,
  response_status integer,
  response_headers jsonb,
  response_body jsonb,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- e-Invoice validation status is stored separately from any future accounting
-- posting status. A document is not Valid until LHDN confirms it.
CREATE TABLE public.myinvois_documents (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  environment text NOT NULL CHECK (environment IN ('sandbox', 'production')),
  internal_reference text NOT NULL,
  submission_uid text,
  lhdn_uuid text,
  lhdn_long_id text,
  lhdn_status text NOT NULL DEFAULT 'not_submitted'
    CHECK (lhdn_status IN (
      'not_submitted',
      'submitted',
      'valid',
      'invalid',
      'cancelled',
      'rejection_requested'
    )),
  validated_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, environment, internal_reference),
  CHECK (
    (lhdn_status = 'valid' AND validated_at IS NOT NULL AND lhdn_uuid IS NOT NULL)
    OR (lhdn_status <> 'valid')
  )
);

INSERT INTO public.permissions (code, description) VALUES
  ('company.read', 'View company profile'),
  ('company.manage', 'Update company profile'),
  ('branch.read', 'View branches'),
  ('branch.manage', 'Create and update branches'),
  ('member.read', 'View company members'),
  ('member.manage', 'Invite and change member roles'),
  ('role.read', 'View roles and permissions'),
  ('audit.read', 'View immutable audit history'),
  ('settings.manage', 'Change company settings'),
  ('period.read', 'View accounting periods'),
  ('period.lock', 'Lock and unlock accounting periods'),
  ('journal.read', 'View journals'),
  ('journal.draft', 'Create and edit draft journals'),
  ('journal.post', 'Post balanced journals'),
  ('journal.reverse', 'Reverse posted journals'),
  ('report.read', 'View reports derived from posted entries'),
  ('einvoice.read', 'View e-Invoice submissions and LHDN status'),
  ('einvoice.submit', 'Submit e-Invoices to MyInvois'),
  ('einvoice.cancel', 'Cancel or reject MyInvois documents');

INSERT INTO public.roles (code, name, description) VALUES
  ('owner', 'Owner', 'Full control of the company, including members and settings'),
  ('admin', 'Administrator', 'Administers the company except ownership transfer'),
  ('accountant', 'Accountant', 'Posts, reverses, locks periods, and submits e-Invoices'),
  ('bookkeeper', 'Bookkeeper', 'Prepares draft journals and views reports'),
  ('auditor', 'Auditor', 'Reads journals, reports, and audit history'),
  ('viewer', 'Viewer', 'Reads company information and reports');

INSERT INTO public.role_permissions (role_code, permission_code)
SELECT 'owner', code FROM public.permissions;

INSERT INTO public.role_permissions (role_code, permission_code)
SELECT 'admin', code FROM public.permissions;
INSERT INTO public.role_permissions (role_code, permission_code) VALUES
  ('accountant', 'company.read'),
  ('accountant', 'branch.read'),
  ('accountant', 'member.read'),
  ('accountant', 'role.read'),
  ('accountant', 'audit.read'),
  ('accountant', 'period.read'),
  ('accountant', 'period.lock'),
  ('accountant', 'journal.read'),
  ('accountant', 'journal.draft'),
  ('accountant', 'journal.post'),
  ('accountant', 'journal.reverse'),
  ('accountant', 'report.read'),
  ('accountant', 'einvoice.read'),
  ('accountant', 'einvoice.submit'),
  ('accountant', 'einvoice.cancel'),
  ('bookkeeper', 'company.read'),
  ('bookkeeper', 'branch.read'),
  ('bookkeeper', 'member.read'),
  ('bookkeeper', 'role.read'),
  ('bookkeeper', 'period.read'),
  ('bookkeeper', 'journal.read'),
  ('bookkeeper', 'journal.draft'),
  ('bookkeeper', 'report.read'),
  ('bookkeeper', 'einvoice.read'),
  ('auditor', 'company.read'),
  ('auditor', 'branch.read'),
  ('auditor', 'member.read'),
  ('auditor', 'role.read'),
  ('auditor', 'audit.read'),
  ('auditor', 'period.read'),
  ('auditor', 'journal.read'),
  ('auditor', 'report.read'),
  ('auditor', 'einvoice.read'),
  ('viewer', 'company.read'),
  ('viewer', 'branch.read'),
  ('viewer', 'report.read');
