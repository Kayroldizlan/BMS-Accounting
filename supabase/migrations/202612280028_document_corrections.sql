-- Cancellation and reversal for credit notes and operations documents.
-- Earlier migrations are left unchanged. No existing business rows are modified.

INSERT INTO public.permissions (code, description) VALUES
  ('ar.credit_note.reverse', 'Reverse posted credit notes'),
  ('ops.reverse', 'Reverse posted stock, asset, equity, cash sale, transfer, and expense records')
ON CONFLICT (code) DO NOTHING;

INSERT INTO public.role_permissions (role_code, permission_code)
SELECT r.role_code, p.code
FROM (VALUES ('owner'), ('admin'), ('accountant')) AS r(role_code)
CROSS JOIN (VALUES ('ar.credit_note.reverse'), ('ops.reverse')) AS p(code)
ON CONFLICT DO NOTHING;

ALTER TABLE public.sales_credit_notes DROP CONSTRAINT sales_credit_notes_status_check;
ALTER TABLE public.sales_credit_notes ADD CONSTRAINT sales_credit_notes_status_check
  CHECK (status IN ('draft', 'posted', 'cancelled', 'reversed'));

ALTER TABLE public.sales_invoice_adjustments DROP CONSTRAINT sales_invoice_adjustments_adjustment_type_check;
ALTER TABLE public.sales_invoice_adjustments ADD CONSTRAINT sales_invoice_adjustments_adjustment_type_check
  CHECK (adjustment_type IN ('credit_note', 'credit_note_reversal', 'debit_note', 'receipt', 'refund'));

DO $$
DECLARE
  t text;
BEGIN
  FOREACH t IN ARRAY ARRAY['cash_sales', 'expenses', 'cash_transfers', 'equity_events'] LOOP
    EXECUTE format('ALTER TABLE public.%I DROP CONSTRAINT %I', t, t || '_status_check');
    EXECUTE format(
      'ALTER TABLE public.%I ADD CONSTRAINT %I CHECK (status IN (''draft'', ''posted'', ''reversed'', ''cancelled''))',
      t, t || '_status_check'
    );
  END LOOP;
END;
$$;

ALTER TABLE public.fixed_assets DROP CONSTRAINT fixed_assets_status_check;
ALTER TABLE public.fixed_assets ADD CONSTRAINT fixed_assets_status_check
  CHECK (status IN ('draft', 'posted', 'disposed', 'reversed', 'cancelled'));

CREATE TABLE public.asset_depreciations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  asset_id uuid NOT NULL REFERENCES public.fixed_assets (id),
  depreciation_date date NOT NULL,
  amount numeric(20,4) NOT NULL CHECK (amount > 0),
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'posted', 'reversed')),
  journal_id uuid REFERENCES public.journal_entries (id),
  created_by uuid REFERENCES public.profiles (id),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX asset_depreciations_company_idx ON public.asset_depreciations (company_id, depreciation_date);
CREATE INDEX asset_depreciations_asset_idx ON public.asset_depreciations (asset_id, status);

CREATE TABLE public.document_corrections (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  document_type text NOT NULL CHECK (document_type IN (
    'sales_credit_note', 'stock_movement', 'fixed_asset', 'asset_depreciation',
    'equity_event', 'cash_sale', 'cash_transfer', 'expense', 'daily_closing'
  )),
  document_id uuid NOT NULL,
  action text NOT NULL CHECK (action IN ('cancel', 'reverse')),
  reason text NOT NULL CHECK (char_length(trim(reason)) > 0 AND char_length(reason) <= 500),
  effective_date date NOT NULL,
  original_journal_id uuid REFERENCES public.journal_entries (id),
  reversal_journal_id uuid REFERENCES public.journal_entries (id),
  parent_correction_id uuid REFERENCES public.document_corrections (id),
  created_by uuid NOT NULL REFERENCES public.profiles (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (document_type, document_id),
  CHECK ((original_journal_id IS NULL) = (reversal_journal_id IS NULL)),
  CHECK (action = 'reverse' OR original_journal_id IS NULL)
);
CREATE INDEX document_corrections_company_idx ON public.document_corrections (company_id, created_at DESC);
CREATE INDEX document_corrections_original_journal_idx ON public.document_corrections (original_journal_id);
CREATE INDEX document_corrections_reversal_journal_idx ON public.document_corrections (reversal_journal_id);
CREATE INDEX document_corrections_parent_idx ON public.document_corrections (parent_correction_id);
CREATE INDEX document_corrections_created_by_idx ON public.document_corrections (created_by);
CREATE INDEX asset_depreciations_journal_idx ON public.asset_depreciations (journal_id);
CREATE INDEX asset_depreciations_created_by_idx ON public.asset_depreciations (created_by);
CREATE INDEX stock_movements_reference_idx ON public.stock_movements (company_id, reference) WHERE reference IS NOT NULL;

-- A reversed daily closing frees its date for a new closing.
ALTER TABLE public.daily_closings DROP CONSTRAINT daily_closings_company_id_closing_date_key;
CREATE UNIQUE INDEX daily_closings_active_date_uidx ON public.daily_closings (company_id, closing_date)
  WHERE status = 'posted';

CREATE TRIGGER document_corrections_immutable
  BEFORE UPDATE OR DELETE ON public.document_corrections
  FOR EACH ROW EXECUTE FUNCTION public.forbid_mutation();

ALTER TABLE public.asset_depreciations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.document_corrections ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.asset_depreciations, public.document_corrections FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.asset_depreciations, public.document_corrections TO authenticated;

CREATE POLICY asset_depreciations_select ON public.asset_depreciations FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ops.asset.manage') OR public.has_permission(company_id, 'report.read'));
CREATE POLICY document_corrections_select ON public.document_corrections FOR SELECT TO authenticated
  USING (
    public.has_permission(company_id, 'audit.read')
    OR CASE document_type
      WHEN 'sales_credit_note' THEN public.has_permission(company_id, 'ar.credit_note.create')
        OR public.has_permission(company_id, 'ar.statement.read')
      WHEN 'stock_movement' THEN public.has_permission(company_id, 'inventory.read')
      WHEN 'cash_sale' THEN public.has_permission(company_id, 'ops.cash_sale.post') OR public.has_permission(company_id, 'report.read')
      WHEN 'expense' THEN public.has_permission(company_id, 'ops.expense.create') OR public.has_permission(company_id, 'report.read')
      WHEN 'cash_transfer' THEN public.has_permission(company_id, 'ops.transfer.post') OR public.has_permission(company_id, 'report.read')
      WHEN 'equity_event' THEN public.has_permission(company_id, 'ops.equity.post') OR public.has_permission(company_id, 'report.read')
      WHEN 'daily_closing' THEN public.has_permission(company_id, 'ops.daily_close') OR public.has_permission(company_id, 'report.read')
      ELSE public.has_permission(company_id, 'ops.asset.manage') OR public.has_permission(company_id, 'report.read')
    END
  );

-- Posted documents can only move to reversed, and only through a recorded correction.
CREATE OR REPLACE FUNCTION public.guard_correctable_document()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
DECLARE
  v_old jsonb;
  v_new jsonb;
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF OLD.status <> 'draft' THEN
      RAISE EXCEPTION 'posted financial documents cannot be deleted';
    END IF;
    RETURN OLD;
  END IF;

  IF OLD.status = 'draft' THEN
    IF NEW.status NOT IN ('draft', 'posted', 'cancelled') THEN
      RAISE EXCEPTION 'invalid document status change';
    END IF;
    IF NEW.status = 'cancelled' AND NOT EXISTS (
      SELECT 1 FROM public.document_corrections c
      WHERE c.document_type = TG_ARGV[0] AND c.document_id = OLD.id AND c.action = 'cancel'
    ) THEN
      RAISE EXCEPTION 'cancellation requires a correction record';
    END IF;
    RETURN NEW;
  END IF;

  v_old := to_jsonb(OLD);
  v_new := to_jsonb(NEW);

  IF OLD.status = 'posted' AND NEW.status = 'reversed' AND (v_old - 'status') = (v_new - 'status') THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.document_corrections c
      WHERE c.document_type = TG_ARGV[0] AND c.document_id = OLD.id AND c.action = 'reverse'
    ) THEN
      RAISE EXCEPTION 'reversal requires a correction record';
    END IF;
    RETURN NEW;
  END IF;

  IF TG_TABLE_NAME = 'fixed_assets' AND OLD.status = 'posted' AND NEW.status = 'posted'
     AND (v_old - 'accumulated_depreciation') = (v_new - 'accumulated_depreciation') THEN
    RETURN NEW;
  END IF;

  -- post_daily_closing links its variance journal right after inserting the row.
  IF TG_TABLE_NAME = 'daily_closings' AND OLD.status = 'posted' AND NEW.status = 'posted'
     AND v_old->>'journal_id' IS NULL AND (v_old - 'journal_id') = (v_new - 'journal_id') THEN
    RETURN NEW;
  END IF;

  RAISE EXCEPTION 'posted financial documents are immutable';
END;
$$;

DROP TRIGGER sales_credit_notes_guard ON public.sales_credit_notes;

DO $$
DECLARE
  r record;
BEGIN
  FOR r IN SELECT * FROM (VALUES
    ('sales_credit_notes', 'sales_credit_note'),
    ('stock_movements', 'stock_movement'),
    ('fixed_assets', 'fixed_asset'),
    ('asset_depreciations', 'asset_depreciation'),
    ('equity_events', 'equity_event'),
    ('cash_sales', 'cash_sale'),
    ('cash_transfers', 'cash_transfer'),
    ('expenses', 'expense'),
    ('daily_closings', 'daily_closing')
  ) AS v(tbl, kind) LOOP
    EXECUTE format(
      'CREATE TRIGGER %I BEFORE UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.guard_correctable_document(%L)',
      r.tbl || '_correction_guard', r.tbl, r.kind
    );
  END LOOP;
END;
$$;

CREATE OR REPLACE FUNCTION public.guard_credit_note_line()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
DECLARE
  v_status text;
BEGIN
  IF TG_OP <> 'INSERT' THEN
    SELECT status INTO v_status FROM public.sales_credit_notes WHERE id = OLD.credit_note_id;
    IF v_status IS DISTINCT FROM 'draft' THEN
      RAISE EXCEPTION 'lines of a non-draft credit note are immutable';
    END IF;
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
  END IF;
  SELECT status INTO v_status FROM public.sales_credit_notes
  WHERE id = NEW.credit_note_id AND company_id = NEW.company_id;
  IF v_status IS DISTINCT FROM 'draft' THEN
    RAISE EXCEPTION 'lines of a non-draft credit note are immutable';
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER sales_credit_note_lines_guard
  BEFORE INSERT OR UPDATE OR DELETE ON public.sales_credit_note_lines
  FOR EACH ROW EXECUTE FUNCTION public.guard_credit_note_line();

CREATE OR REPLACE FUNCTION public.guard_credit_note_tax()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_invoice_tax numeric(20,4);
  v_credited_tax numeric(20,4);
BEGIN
  IF NEW.credit_date < (SELECT i.invoice_date FROM public.sales_invoices i WHERE i.id = NEW.invoice_id) THEN
    RAISE EXCEPTION 'credit note date cannot be before the invoice date';
  END IF;
  SELECT i.tax_total + COALESCE((
    SELECT sum(d.tax_total) FROM public.sales_debit_notes d
    WHERE d.invoice_id = i.id AND d.status = 'posted'
  ), 0) INTO v_invoice_tax FROM public.sales_invoices i WHERE i.id = NEW.invoice_id;
  SELECT COALESCE(sum(tax_total), 0) INTO v_credited_tax FROM public.sales_credit_notes
  WHERE invoice_id = NEW.invoice_id AND status = 'posted' AND id <> NEW.id;
  IF v_credited_tax + NEW.tax_total > v_invoice_tax THEN
    RAISE EXCEPTION 'credit note tax exceeds the invoice tax';
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER sales_credit_notes_tax_guard
  BEFORE UPDATE OF status ON public.sales_credit_notes
  FOR EACH ROW WHEN (OLD.status = 'draft' AND NEW.status = 'posted')
  EXECUTE FUNCTION public.guard_credit_note_tax();

-- Serialize MyInvois queueing with credit note reversal.
CREATE OR REPLACE FUNCTION public.guard_credit_note_submission()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_status text;
BEGIN
  IF NEW.source_type = 'sales_credit_note' AND NEW.status IN ('queued', 'submitted', 'valid') THEN
    SELECT status INTO v_status FROM public.sales_credit_notes
    WHERE id = NEW.source_id AND company_id = NEW.company_id FOR UPDATE;
    IF v_status IS DISTINCT FROM 'posted' THEN
      RAISE EXCEPTION 'only a posted credit note can be queued for MyInvois';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER ar_myinvois_credit_note_guard
  BEFORE INSERT OR UPDATE OF status ON public.ar_myinvois_submissions
  FOR EACH ROW EXECUTE FUNCTION public.guard_credit_note_submission();

CREATE OR REPLACE FUNCTION public.assert_open_period(p_company_id uuid, p_date date)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_status text;
BEGIN
  SELECT status INTO v_status FROM public.fiscal_periods
  WHERE company_id = p_company_id AND p_date BETWEEN starts_on AND ends_on
  FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'journal date does not belong to a fiscal period'; END IF;
  IF v_status <> 'open' THEN RAISE EXCEPTION 'cannot post into a locked or closed period'; END IF;
END;
$$;

-- Zero-cost stock movements have no journal, so check the period here too.
CREATE OR REPLACE FUNCTION public.guard_stock_movement_period()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF TG_TABLE_NAME = 'daily_closings' THEN
    PERFORM public.assert_open_period(NEW.company_id, NEW.closing_date);
  ELSE
    PERFORM public.assert_open_period(NEW.company_id, NEW.movement_date);
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER stock_movements_period_guard
  BEFORE INSERT ON public.stock_movements
  FOR EACH ROW EXECUTE FUNCTION public.guard_stock_movement_period();
CREATE TRIGGER daily_closings_period_guard
  BEFORE INSERT ON public.daily_closings
  FOR EACH ROW EXECUTE FUNCTION public.guard_stock_movement_period();

CREATE OR REPLACE FUNCTION public.guard_cash_sale_product()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NEW.product_id IS NOT NULL THEN
    IF NEW.quantity IS NULL OR NEW.quantity <= 0 THEN
      RAISE EXCEPTION 'stock quantity is required for a product sale';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM public.products WHERE id = NEW.product_id AND company_id = NEW.company_id) THEN
      RAISE EXCEPTION 'product does not belong to this company';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER cash_sales_product_guard
  BEFORE INSERT ON public.cash_sales
  FOR EACH ROW EXECUTE FUNCTION public.guard_cash_sale_product();

CREATE OR REPLACE FUNCTION public.audit_invoice_cancellation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NOT NULL THEN
    PERFORM public.write_audit(
      NEW.company_id, 'invoice.cancelled', 'sales_invoice', NEW.id::text,
      jsonb_build_object('status', OLD.status), jsonb_build_object('status', NEW.status)
    );
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER sales_invoices_cancel_audit
  AFTER UPDATE OF status ON public.sales_invoices
  FOR EACH ROW WHEN (NEW.status = 'cancelled' AND OLD.status IS DISTINCT FROM 'cancelled')
  EXECUTE FUNCTION public.audit_invoice_cancellation();

-- Depreciation gets its own record so each posting has a unique journal source.
CREATE OR REPLACE FUNCTION public.post_asset_depreciation(p_asset_id uuid, p_date date, p_amount numeric)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_asset public.fixed_assets%ROWTYPE;
  v_settings public.ops_settings%ROWTYPE;
  v_id uuid;
  v_journal uuid;
BEGIN
  SELECT * INTO v_asset FROM public.fixed_assets WHERE id = p_asset_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'asset not found'; END IF;
  PERFORM public.require_permission(v_asset.company_id, 'ops.asset.manage');
  IF v_asset.status <> 'posted' THEN RAISE EXCEPTION 'only a posted asset can be depreciated'; END IF;
  p_amount := round(p_amount, 4);
  IF p_amount IS NULL OR p_amount <= 0 THEN RAISE EXCEPTION 'depreciation amount must be positive'; END IF;
  IF p_date IS NULL OR p_date < v_asset.acquired_on THEN
    RAISE EXCEPTION 'depreciation date cannot be before the acquisition date';
  END IF;
  IF v_asset.accumulated_depreciation + p_amount > v_asset.cost - v_asset.residual_value THEN
    RAISE EXCEPTION 'depreciation exceeds the depreciable amount';
  END IF;
  v_settings := public.ops_settings_for(v_asset.company_id);
  INSERT INTO public.asset_depreciations (company_id, asset_id, depreciation_date, amount, created_by)
  VALUES (v_asset.company_id, v_asset.id, p_date, p_amount, auth.uid())
  RETURNING id INTO v_id;
  v_journal := public.ops_post_journal(
    v_asset.company_id, p_date, 'Depreciation ' || v_asset.asset_code, 'fixed_asset', v_id, 'ops.asset.manage',
    jsonb_build_array(
      jsonb_build_object('account_id', v_settings.dep_expense_account_id, 'debit', p_amount, 'credit', 0),
      jsonb_build_object('account_id', v_settings.accum_dep_account_id, 'debit', 0, 'credit', p_amount)
    )
  );
  UPDATE public.asset_depreciations SET status = 'posted', journal_id = v_journal WHERE id = v_id;
  UPDATE public.fixed_assets
  SET accumulated_depreciation = accumulated_depreciation + p_amount
  WHERE id = v_asset.id;
  PERFORM public.write_audit(
    v_asset.company_id, 'asset_depreciation.posted', 'asset_depreciation', v_id::text, NULL,
    jsonb_build_object('asset_id', v_asset.id, 'amount', p_amount, 'journal_id', v_journal)
  );
  RETURN v_journal;
END;
$$;

-- Create and post in one transaction so a failed post leaves no orphan draft.
CREATE OR REPLACE FUNCTION public.record_cash_sale(
  p_company_id uuid, p_date date, p_method text, p_description text, p_amount numeric,
  p_product_id uuid DEFAULT NULL, p_quantity numeric DEFAULT NULL
)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_id uuid;
BEGIN
  v_id := public.create_cash_sale(p_company_id, p_date, p_method, p_description, p_amount, p_product_id, p_quantity);
  PERFORM public.post_cash_sale(v_id);
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.record_cash_transfer(
  p_company_id uuid, p_date date, p_from uuid, p_to uuid, p_amount numeric, p_description text
)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_id uuid;
BEGIN
  v_id := public.create_cash_transfer(p_company_id, p_date, p_from, p_to, p_amount, p_description);
  PERFORM public.post_cash_transfer(v_id);
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.record_equity_event(
  p_company_id uuid, p_date date, p_event_type text, p_amount numeric, p_method text, p_description text
)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_id uuid;
BEGIN
  v_id := public.create_equity_event(p_company_id, p_date, p_event_type, p_amount, p_method, p_description);
  PERFORM public.post_equity_event(v_id);
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.record_expense(
  p_company_id uuid, p_date date, p_payee text, p_description text, p_amount numeric,
  p_method text, p_expense_account_id uuid, p_document_kind text DEFAULT 'expense'
)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_id uuid;
BEGIN
  PERFORM public.require_permission(p_company_id, 'ops.expense.post');
  v_id := public.create_expense(p_company_id, p_date, p_payee, p_description, p_amount, p_method, p_expense_account_id, p_document_kind);
  PERFORM public.post_expense(v_id);
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.record_fixed_asset(
  p_company_id uuid, p_code text, p_name text, p_acquired_on date, p_cost numeric,
  p_residual numeric, p_life_months integer, p_method text DEFAULT 'bank'
)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_id uuid;
BEGIN
  v_id := public.create_fixed_asset(p_company_id, p_code, p_name, p_acquired_on, p_cost, p_residual, p_life_months);
  PERFORM public.post_fixed_asset(v_id, p_method);
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.reverse_document_journal(
  p_company_id uuid,
  p_journal_id uuid,
  p_source_id uuid,
  p_permission text,
  p_date date,
  p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_original public.journal_entries%ROWTYPE;
  v_reversal_id uuid;
BEGIN
  SELECT * INTO v_original FROM public.journal_entries WHERE id = p_journal_id FOR UPDATE;
  IF NOT FOUND OR v_original.company_id <> p_company_id OR v_original.source_id IS DISTINCT FROM p_source_id
     OR v_original.source_type NOT IN (
       'sales_credit_note', 'cash_sale', 'expense', 'payment_voucher', 'cash_transfer', 'stock_receipt',
       'stock_adjustment', 'fixed_asset', 'equity_event', 'loan_event', 'other_income', 'daily_close'
     ) THEN
    RAISE EXCEPTION 'document journal does not match the source record';
  END IF;
  IF v_original.status <> 'posted' THEN
    RAISE EXCEPTION 'document journal is not posted';
  END IF;
  IF p_date < v_original.journal_date THEN
    RAISE EXCEPTION 'reversal date cannot be before the original journal date';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.bank_statement_lines b
    JOIN public.journal_lines jl ON jl.id = b.matched_journal_line_id
    WHERE jl.journal_id = v_original.id
  ) THEN
    RAISE EXCEPTION 'a bank-reconciled document cannot be reversed';
  END IF;

  INSERT INTO public.journal_entries (
    company_id, branch_id, journal_date, description, source_type, source_id, status, reversal_of_id, created_by
  ) VALUES (
    v_original.company_id, v_original.branch_id, p_date,
    'Reversal of ' || v_original.journal_number || ': ' || p_reason,
    'reversal', v_original.id, 'draft', v_original.id, auth.uid()
  ) RETURNING id INTO v_reversal_id;

  INSERT INTO public.journal_lines (company_id, journal_id, line_number, account_id, description, debit, credit)
  SELECT company_id, v_reversal_id, line_number, account_id, description, credit, debit
  FROM public.journal_lines WHERE journal_id = v_original.id ORDER BY line_number;

  PERFORM public.post_journal_authorized(v_reversal_id, p_permission, 'reversal');
  UPDATE public.journal_entries SET status = 'reversed' WHERE id = v_original.id AND status = 'posted';
  INSERT INTO public.journal_reversals (company_id, original_journal_id, reversal_journal_id, reason, reversed_by)
  VALUES (v_original.company_id, v_original.id, v_reversal_id, p_reason, auth.uid());
  PERFORM public.write_audit(
    v_original.company_id, 'journal.reversed', 'journal_entry', v_original.id::text,
    jsonb_build_object('status', 'posted'),
    jsonb_build_object('status', 'reversed', 'reversal_journal_id', v_reversal_id, 'reason', p_reason)
  );
  RETURN v_reversal_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.record_document_correction(
  p_company_id uuid,
  p_type text,
  p_id uuid,
  p_action text,
  p_date date,
  p_reason text,
  p_original_journal uuid,
  p_reversal_journal uuid,
  p_parent uuid DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid;
BEGIN
  INSERT INTO public.document_corrections (
    company_id, document_type, document_id, action, reason, effective_date,
    original_journal_id, reversal_journal_id, parent_correction_id, created_by
  ) VALUES (
    p_company_id, p_type, p_id, p_action, p_reason, p_date,
    p_original_journal, p_reversal_journal, p_parent, auth.uid()
  ) RETURNING id INTO v_id;

  PERFORM public.write_audit(
    p_company_id,
    p_type || CASE WHEN p_action = 'cancel' THEN '.cancelled' ELSE '.reversed' END,
    p_type, p_id::text,
    jsonb_build_object('status', CASE WHEN p_action = 'cancel' THEN 'draft' ELSE 'posted' END, 'journal_id', p_original_journal),
    jsonb_build_object(
      'status', CASE WHEN p_action = 'cancel' THEN 'cancelled' ELSE 'reversed' END,
      'correction_id', v_id, 'reason', p_reason, 'effective_date', p_date,
      'reversal_journal_id', p_reversal_journal, 'parent_correction_id', p_parent
    )
  );
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.reverse_stock_movement_internal(
  p_id uuid, p_date date, p_reason text, p_parent uuid
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_move public.stock_movements%ROWTYPE;
  v_product public.products%ROWTYPE;
  v_reversal uuid;
  v_correction uuid;
BEGIN
  SELECT * INTO v_move FROM public.stock_movements WHERE id = p_id FOR UPDATE;
  IF v_move.status <> 'posted' THEN RAISE EXCEPTION 'only a posted document can be reversed'; END IF;
  IF p_date < v_move.movement_date THEN
    RAISE EXCEPTION 'reversal date cannot be before the original document date';
  END IF;
  SELECT * INTO v_product FROM public.products WHERE id = v_move.product_id FOR UPDATE;
  IF v_product.quantity_on_hand - v_move.quantity < 0 THEN
    RAISE EXCEPTION 'stock cannot go negative';
  END IF;
  PERFORM public.assert_open_period(v_move.company_id, p_date);
  IF v_move.journal_id IS NOT NULL THEN
    v_reversal := public.reverse_document_journal(v_move.company_id, v_move.journal_id, v_move.id, 'ops.reverse', p_date, p_reason);
  END IF;
  v_correction := public.record_document_correction(
    v_move.company_id, 'stock_movement', v_move.id, 'reverse', p_date, p_reason, v_move.journal_id, v_reversal, p_parent
  );
  UPDATE public.products SET quantity_on_hand = quantity_on_hand - v_move.quantity WHERE id = v_product.id;
  UPDATE public.stock_movements SET status = 'reversed' WHERE id = v_move.id;
  RETURN v_correction;
END;
$$;

CREATE OR REPLACE FUNCTION public.correct_document(
  p_document_type text,
  p_document_id uuid,
  p_action text,
  p_effective_date date,
  p_reason text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_table text;
  v_date_col text;
  v_cancel_perm text;
  v_reverse_perm text := 'ops.reverse';
  v_company uuid;
  v_status text;
  v_doc_date date;
  v_journal uuid;
  v_reversal uuid;
  v_correction uuid;
  v_reason text := trim(COALESCE(p_reason, ''));
  v_date date := p_effective_date;
  v_note public.sales_credit_notes%ROWTYPE;
  v_invoice public.sales_invoices%ROWTYPE;
  v_asset public.fixed_assets%ROWTYPE;
  v_dep public.asset_depreciations%ROWTYPE;
  v_move public.stock_movements%ROWTYPE;
  v_sale public.cash_sales%ROWTYPE;
  v_outstanding numeric(20,4);
  v_moves integer := 0;
BEGIN
  CASE p_document_type
    WHEN 'sales_credit_note' THEN
      v_table := 'sales_credit_notes'; v_date_col := 'credit_date';
      v_cancel_perm := 'ar.credit_note.create'; v_reverse_perm := 'ar.credit_note.reverse';
    WHEN 'stock_movement' THEN
      v_table := 'stock_movements'; v_date_col := 'movement_date'; v_cancel_perm := 'inventory.manage';
    WHEN 'fixed_asset' THEN
      v_table := 'fixed_assets'; v_date_col := 'acquired_on'; v_cancel_perm := 'ops.asset.manage';
    WHEN 'asset_depreciation' THEN
      v_table := 'asset_depreciations'; v_date_col := 'depreciation_date'; v_cancel_perm := 'ops.asset.manage';
    WHEN 'equity_event' THEN
      v_table := 'equity_events'; v_date_col := 'event_date'; v_cancel_perm := 'ops.equity.post';
    WHEN 'cash_sale' THEN
      v_table := 'cash_sales'; v_date_col := 'sale_date'; v_cancel_perm := 'ops.cash_sale.post';
    WHEN 'cash_transfer' THEN
      v_table := 'cash_transfers'; v_date_col := 'transfer_date'; v_cancel_perm := 'ops.transfer.post';
    WHEN 'expense' THEN
      v_table := 'expenses'; v_date_col := 'expense_date'; v_cancel_perm := 'ops.expense.create';
    WHEN 'daily_closing' THEN
      v_table := 'daily_closings'; v_date_col := 'closing_date'; v_cancel_perm := 'ops.daily_close';
    ELSE
      RAISE EXCEPTION 'unsupported document type';
  END CASE;

  IF p_action IS NULL OR p_action NOT IN ('cancel', 'reverse') THEN
    RAISE EXCEPTION 'unsupported correction action';
  END IF;

  -- Lock the parent asset first so depreciation and asset corrections share a lock order.
  IF p_document_type = 'asset_depreciation' THEN
    PERFORM 1 FROM public.fixed_assets a
    JOIN public.asset_depreciations d ON d.asset_id = a.id
    WHERE d.id = p_document_id FOR UPDATE OF a;
  END IF;

  EXECUTE format('SELECT company_id, status, %I, journal_id FROM public.%I WHERE id = $1 FOR UPDATE', v_date_col, v_table)
    INTO v_company, v_status, v_doc_date, v_journal USING p_document_id;
  IF v_company IS NULL THEN RAISE EXCEPTION 'document not found'; END IF;

  PERFORM public.require_permission(v_company, CASE WHEN p_action = 'cancel' THEN v_cancel_perm ELSE v_reverse_perm END);

  IF v_reason = '' THEN RAISE EXCEPTION 'correction reason is required'; END IF;
  IF char_length(v_reason) > 500 THEN RAISE EXCEPTION 'correction reason is too long'; END IF;
  IF v_status IN ('cancelled', 'reversed') THEN RAISE EXCEPTION 'document is already corrected'; END IF;

  IF p_action = 'cancel' THEN
    IF v_status <> 'draft' THEN RAISE EXCEPTION 'only a draft document can be cancelled'; END IF;
    IF p_document_type IN ('stock_movement', 'asset_depreciation', 'daily_closing') THEN
      RAISE EXCEPTION 'this document type cannot be cancelled';
    END IF;
    v_correction := public.record_document_correction(
      v_company, p_document_type, p_document_id, 'cancel', COALESCE(v_date, CURRENT_DATE), v_reason, NULL, NULL
    );
    EXECUTE format('UPDATE public.%I SET status = ''cancelled'' WHERE id = $1', v_table) USING p_document_id;
    RETURN v_correction;
  END IF;

  IF v_status <> 'posted' THEN RAISE EXCEPTION 'only a posted document can be reversed'; END IF;
  IF v_date IS NULL THEN RAISE EXCEPTION 'reversal date is required'; END IF;
  IF v_date < v_doc_date THEN RAISE EXCEPTION 'reversal date cannot be before the original document date'; END IF;

  IF p_document_type = 'stock_movement' THEN
    SELECT * INTO v_move FROM public.stock_movements WHERE id = p_document_id;
    IF v_move.movement_type = 'sale' AND EXISTS (
      SELECT 1 FROM public.cash_sales s WHERE s.company_id = v_company AND s.id::text = v_move.reference
    ) THEN
      RAISE EXCEPTION 'reverse the cash sale that created this stock movement';
    END IF;
    RETURN public.reverse_stock_movement_internal(p_document_id, v_date, v_reason, NULL);
  END IF;

  IF v_journal IS NULL AND p_document_type <> 'daily_closing' THEN
    RAISE EXCEPTION 'document journal does not match the source record';
  END IF;

  IF p_document_type = 'sales_credit_note' THEN
    SELECT * INTO v_note FROM public.sales_credit_notes WHERE id = p_document_id;
    SELECT * INTO v_invoice FROM public.sales_invoices WHERE id = v_note.invoice_id FOR UPDATE;
    IF EXISTS (
      SELECT 1 FROM public.ar_myinvois_submissions
      WHERE company_id = v_company AND source_type = 'sales_credit_note' AND source_id = v_note.id
        AND status IN ('queued', 'submitted', 'valid')
    ) THEN
      RAISE EXCEPTION 'a credit note queued or submitted to MyInvois cannot be reversed';
    END IF;
    v_outstanding := v_invoice.outstanding_amount + v_note.total;
    IF v_invoice.status NOT IN ('posted', 'partially_paid', 'paid', 'overdue', 'credited') OR v_outstanding > v_invoice.total + COALESCE((
      SELECT sum(d.total) FROM public.sales_debit_notes d WHERE d.invoice_id = v_invoice.id AND d.status = 'posted'
    ), 0) THEN
      RAISE EXCEPTION 'invoice balance cannot be restored';
    END IF;
  ELSIF p_document_type = 'fixed_asset' THEN
    SELECT * INTO v_asset FROM public.fixed_assets WHERE id = p_document_id;
    IF v_asset.accumulated_depreciation <> 0 OR EXISTS (
      SELECT 1 FROM public.asset_depreciations WHERE asset_id = v_asset.id AND status = 'posted'
    ) THEN
      RAISE EXCEPTION 'reverse the asset depreciation first';
    END IF;
  ELSIF p_document_type = 'asset_depreciation' THEN
    SELECT * INTO v_dep FROM public.asset_depreciations WHERE id = p_document_id;
    SELECT * INTO v_asset FROM public.fixed_assets WHERE id = v_dep.asset_id;
    IF v_asset.status <> 'posted' OR v_asset.accumulated_depreciation < v_dep.amount THEN
      RAISE EXCEPTION 'asset depreciation balance cannot be restored';
    END IF;
  END IF;

  IF v_journal IS NOT NULL THEN
    v_reversal := public.reverse_document_journal(v_company, v_journal, p_document_id, v_reverse_perm, v_date, v_reason);
  ELSE
    PERFORM public.assert_open_period(v_company, v_date);
  END IF;
  v_correction := public.record_document_correction(
    v_company, p_document_type, p_document_id, 'reverse', v_date, v_reason, v_journal, v_reversal
  );

  IF p_document_type = 'sales_credit_note' THEN
    UPDATE public.sales_invoices
    SET outstanding_amount = v_outstanding,
        status = CASE
          WHEN status IN ('posted', 'partially_paid', 'overdue') THEN status
          WHEN EXISTS (
            SELECT 1 FROM public.customer_receipt_allocations a
            WHERE a.invoice_id = v_invoice.id AND a.status = 'posted'
          ) THEN 'partially_paid'
          ELSE 'posted'
        END
    WHERE id = v_invoice.id;
    INSERT INTO public.sales_invoice_adjustments (company_id, invoice_id, adjustment_type, source_id, amount)
    VALUES (v_company, v_invoice.id, 'credit_note_reversal', v_note.id, v_note.total);
    INSERT INTO public.sales_invoice_events (company_id, invoice_id, event_type, detail, created_by)
    VALUES (v_company, v_invoice.id, 'credit_reversed',
      jsonb_build_object('credit_note_id', v_note.id, 'amount', v_note.total, 'reason', v_reason), auth.uid());
  ELSIF p_document_type = 'asset_depreciation' THEN
    UPDATE public.fixed_assets
    SET accumulated_depreciation = accumulated_depreciation - v_dep.amount
    WHERE id = v_asset.id;
  ELSIF p_document_type = 'cash_sale' THEN
    SELECT * INTO v_sale FROM public.cash_sales WHERE id = p_document_id;
    FOR v_move IN
      SELECT * FROM public.stock_movements
      WHERE company_id = v_company AND movement_type = 'sale' AND reference = v_sale.id::text AND status = 'posted'
      ORDER BY id
    LOOP
      PERFORM public.reverse_stock_movement_internal(v_move.id, v_date, v_reason, v_correction);
      v_moves := v_moves + 1;
    END LOOP;
    IF v_sale.product_id IS NOT NULL AND v_sale.quantity IS NOT NULL AND v_moves <> 1 THEN
      RAISE EXCEPTION 'cash sale stock movement is missing or inconsistent';
    END IF;
  END IF;

  EXECUTE format('UPDATE public.%I SET status = ''reversed'' WHERE id = $1', v_table) USING p_document_id;
  RETURN v_correction;
END;
$$;

CREATE OR REPLACE FUNCTION public.match_bank_statement_line(p_line_id uuid, p_journal_line_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_line public.bank_statement_lines%ROWTYPE;
  v_journal_line public.journal_lines%ROWTYPE;
  v_status text;
BEGIN
  SELECT * INTO v_line FROM public.bank_statement_lines WHERE id = p_line_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'statement line not found'; END IF;
  PERFORM public.require_permission(v_line.company_id, 'ops.reconcile');
  SELECT * INTO v_journal_line FROM public.journal_lines WHERE id = p_journal_line_id;
  IF NOT FOUND OR v_journal_line.company_id <> v_line.company_id OR v_journal_line.account_id <> v_line.account_id THEN
    RAISE EXCEPTION 'journal line does not match this bank account';
  END IF;
  SELECT status INTO v_status FROM public.journal_entries WHERE id = v_journal_line.journal_id FOR UPDATE;
  IF v_status IS DISTINCT FROM 'posted' THEN
    RAISE EXCEPTION 'only a posted journal line can be matched';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.bank_statement_lines
    WHERE matched_journal_line_id = p_journal_line_id AND id <> p_line_id
  ) THEN
    RAISE EXCEPTION 'journal line is already matched';
  END IF;
  UPDATE public.bank_statement_lines SET matched_journal_line_id = p_journal_line_id WHERE id = p_line_id;
  PERFORM public.write_audit(
    v_line.company_id, 'bank_statement.matched', 'bank_statement_line', p_line_id::text,
    jsonb_build_object('matched_journal_line_id', v_line.matched_journal_line_id),
    jsonb_build_object('matched_journal_line_id', p_journal_line_id)
  );
END;
$$;

CREATE INDEX bank_statement_lines_match_idx ON public.bank_statement_lines (matched_journal_line_id)
  WHERE matched_journal_line_id IS NOT NULL;

CREATE OR REPLACE FUNCTION public.unmatch_bank_statement_line(p_line_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_line public.bank_statement_lines%ROWTYPE;
BEGIN
  SELECT * INTO v_line FROM public.bank_statement_lines WHERE id = p_line_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'statement line not found'; END IF;
  PERFORM public.require_permission(v_line.company_id, 'ops.reconcile');
  IF v_line.matched_journal_line_id IS NULL THEN RAISE EXCEPTION 'statement line is not matched'; END IF;
  UPDATE public.bank_statement_lines SET matched_journal_line_id = NULL WHERE id = p_line_id;
  PERFORM public.write_audit(
    v_line.company_id, 'bank_statement.unmatched', 'bank_statement_line', p_line_id::text,
    jsonb_build_object('matched_journal_line_id', v_line.matched_journal_line_id),
    jsonb_build_object('matched_journal_line_id', NULL)
  );
END;
$$;

-- Every reversal path, including receipts and payables, respects bank reconciliation.
CREATE OR REPLACE FUNCTION public.guard_reconciled_journal_reversal()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM public.bank_statement_lines b
    JOIN public.journal_lines jl ON jl.id = b.matched_journal_line_id
    WHERE jl.journal_id = OLD.id
  ) THEN
    RAISE EXCEPTION 'a bank-reconciled document cannot be reversed';
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER journal_entries_reconciled_reversal_guard
  BEFORE UPDATE OF status ON public.journal_entries
  FOR EACH ROW WHEN (OLD.status = 'posted' AND NEW.status = 'reversed')
  EXECUTE FUNCTION public.guard_reconciled_journal_reversal();

-- System journals are reversed only through their source documents.
CREATE OR REPLACE FUNCTION public.reverse_journal(p_journal_id uuid, p_reversal_date date, p_reason text)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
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
  IF v_original.source_type NOT IN ('manual', 'opening_balance') THEN
    RAISE EXCEPTION 'system journals must be reversed through their source document';
  END IF;
  IF p_reason IS NULL OR length(trim(p_reason)) = 0 THEN
    RAISE EXCEPTION 'reversal reason is required';
  END IF;
  IF p_reversal_date IS NULL OR p_reversal_date < v_original.journal_date THEN
    RAISE EXCEPTION 'reversal date cannot be before the original journal date';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.bank_statement_lines b
    JOIN public.journal_lines jl ON jl.id = b.matched_journal_line_id
    WHERE jl.journal_id = v_original.id
  ) THEN
    RAISE EXCEPTION 'a bank-reconciled document cannot be reversed';
  END IF;

  INSERT INTO public.journal_entries (
    company_id, branch_id, journal_date, description, source_type, status, reversal_of_id, created_by
  ) VALUES (
    v_original.company_id, v_original.branch_id, p_reversal_date,
    'Reversal of ' || COALESCE(v_original.journal_number, v_original.id::text),
    'reversal', 'draft', v_original.id, auth.uid()
  )
  RETURNING id INTO v_reversal_id;

  INSERT INTO public.journal_lines (company_id, journal_id, line_number, account_id, description, debit, credit)
  SELECT company_id, v_reversal_id, line_number, account_id, description, credit, debit
  FROM public.journal_lines WHERE journal_id = v_original.id ORDER BY line_number;

  PERFORM public.post_journal_authorized(v_reversal_id, 'journal.reverse', 'reversal');

  UPDATE public.journal_entries SET status = 'reversed' WHERE id = v_original.id AND status = 'posted';
  IF NOT FOUND THEN RAISE EXCEPTION 'journal could not be marked reversed'; END IF;

  INSERT INTO public.journal_reversals (company_id, original_journal_id, reversal_journal_id, reason, reversed_by)
  VALUES (v_original.company_id, v_original.id, v_reversal_id, trim(p_reason), auth.uid());

  PERFORM public.write_audit(
    v_original.company_id, 'journal.reversed', 'journal_entry', v_original.id::text,
    jsonb_build_object('status', 'posted'),
    jsonb_build_object('status', 'reversed', 'reversal_journal_id', v_reversal_id)
  );
  RETURN v_reversal_id;
END;
$$;

-- Customer statements keep a reversed credit note on its date and offset it on the reversal date.
CREATE OR REPLACE FUNCTION public.customer_statement_opening(p_company_id uuid, p_customer_id uuid, p_from date)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_balance numeric(20,4);
BEGIN
  PERFORM public.require_permission(p_company_id, 'ar.statement.read');
  PERFORM public.ar_customer_in_company(p_company_id, p_customer_id);
  SELECT
    COALESCE((SELECT sum(total) FROM public.sales_invoices WHERE company_id = p_company_id AND customer_id = p_customer_id AND status IN ('posted', 'partially_paid', 'paid', 'overdue', 'credited') AND invoice_date < p_from), 0)
    + COALESCE((SELECT sum(total) FROM public.sales_debit_notes WHERE company_id = p_company_id AND customer_id = p_customer_id AND status = 'posted' AND debit_date < p_from), 0)
    + COALESCE((SELECT sum(amount) FROM public.customer_refunds WHERE company_id = p_company_id AND customer_id = p_customer_id AND status = 'posted' AND refund_date < p_from), 0)
    - COALESCE((SELECT sum(total) FROM public.sales_credit_notes WHERE company_id = p_company_id AND customer_id = p_customer_id AND status IN ('posted', 'reversed') AND credit_date < p_from), 0)
    + COALESCE((
        SELECT sum(n.total) FROM public.sales_credit_notes n
        JOIN public.document_corrections c ON c.document_type = 'sales_credit_note' AND c.document_id = n.id AND c.action = 'reverse'
        WHERE n.company_id = p_company_id AND n.customer_id = p_customer_id AND n.status = 'reversed' AND c.effective_date < p_from
      ), 0)
    - COALESCE((SELECT sum(amount) FROM public.customer_receipts WHERE company_id = p_company_id AND customer_id = p_customer_id AND status = 'posted' AND receipt_date < p_from), 0)
  INTO v_balance;
  RETURN v_balance;
END;
$$;

CREATE OR REPLACE FUNCTION public.customer_statement(p_company_id uuid, p_customer_id uuid, p_from date, p_to date)
RETURNS TABLE (
  entry_date date,
  document_type text,
  document_number text,
  debit numeric,
  credit numeric,
  balance numeric
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_opening numeric(20,4);
BEGIN
  PERFORM public.require_permission(p_company_id, 'ar.statement.read');
  PERFORM public.ar_customer_in_company(p_company_id, p_customer_id);
  v_opening := public.customer_statement_opening(p_company_id, p_customer_id, p_from);
  RETURN QUERY
  WITH movements AS (
    SELECT p_from AS entry_date, 'opening'::text AS document_type, 'OPENING'::text AS document_number, v_opening AS debit, 0::numeric AS credit, 0 AS sort_key
    UNION ALL
    SELECT invoice_date, 'invoice', invoice_number, total, 0::numeric, 1
    FROM public.sales_invoices
    WHERE company_id = p_company_id AND customer_id = p_customer_id
      AND status IN ('posted', 'partially_paid', 'paid', 'overdue', 'credited')
      AND invoice_date BETWEEN p_from AND p_to
    UNION ALL
    SELECT credit_date, 'credit_note', credit_note_number, 0, total, 2
    FROM public.sales_credit_notes
    WHERE company_id = p_company_id AND customer_id = p_customer_id AND status IN ('posted', 'reversed')
      AND credit_date BETWEEN p_from AND p_to
    UNION ALL
    SELECT c.effective_date, 'credit_note_reversal', n.credit_note_number, n.total, 0, 3
    FROM public.sales_credit_notes n
    JOIN public.document_corrections c ON c.document_type = 'sales_credit_note' AND c.document_id = n.id AND c.action = 'reverse'
    WHERE n.company_id = p_company_id AND n.customer_id = p_customer_id AND n.status = 'reversed'
      AND c.effective_date BETWEEN p_from AND p_to
    UNION ALL
    SELECT debit_date, 'debit_note', debit_note_number, total, 0, 4
    FROM public.sales_debit_notes
    WHERE company_id = p_company_id AND customer_id = p_customer_id AND status = 'posted'
      AND debit_date BETWEEN p_from AND p_to
    UNION ALL
    SELECT receipt_date, 'receipt', receipt_number, 0, amount, 5
    FROM public.customer_receipts
    WHERE company_id = p_company_id AND customer_id = p_customer_id AND status = 'posted'
      AND receipt_date BETWEEN p_from AND p_to
    UNION ALL
    SELECT r.refund_date, 'refund', r.refund_number, r.amount, 0, 6
    FROM public.customer_refunds r
    WHERE r.company_id = p_company_id AND r.customer_id = p_customer_id AND r.status = 'posted'
      AND r.refund_date BETWEEN p_from AND p_to
  )
  SELECT m.entry_date, m.document_type, m.document_number, m.debit, m.credit,
         sum(m.debit - m.credit) OVER (ORDER BY m.entry_date, m.sort_key, m.document_number)
  FROM movements m
  ORDER BY m.entry_date, m.sort_key, m.document_number;
END;
$$;

-- Clients may only draft manual journals.
CREATE POLICY journal_entries_manual_insert ON public.journal_entries AS RESTRICTIVE FOR INSERT TO authenticated
  WITH CHECK (source_type = 'manual' AND source_id IS NULL AND reversal_of_id IS NULL);
CREATE POLICY journal_entries_manual_update ON public.journal_entries AS RESTRICTIVE FOR UPDATE TO authenticated
  USING (source_type = 'manual')
  WITH CHECK (source_type = 'manual' AND source_id IS NULL AND reversal_of_id IS NULL);

-- Read access needed by report-only roles.
CREATE POLICY fiscal_years_report_select ON public.fiscal_years FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'report.read'));
CREATE POLICY fiscal_periods_report_select ON public.fiscal_periods FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'report.read'));
CREATE POLICY customers_statement_select ON public.customers FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.statement.read') OR public.has_permission(company_id, 'ar.aging.read'));
CREATE POLICY ar_settings_einvoice_select ON public.ar_settings FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'einvoice.read'));

REVOKE ALL ON FUNCTION public.guard_correctable_document() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_credit_note_line() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_credit_note_tax() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_credit_note_submission() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_stock_movement_period() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_cash_sale_product() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.audit_invoice_cancellation() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_reconciled_journal_reversal() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.assert_open_period(uuid, date) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.reverse_document_journal(uuid, uuid, uuid, text, date, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.record_document_correction(uuid, text, uuid, text, date, text, uuid, uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.reverse_stock_movement_internal(uuid, date, text, uuid) FROM PUBLIC, anon, authenticated;

DO $$
DECLARE
  f text;
BEGIN
  FOREACH f IN ARRAY ARRAY[
    'public.correct_document(text, uuid, text, date, text)',
    'public.post_asset_depreciation(uuid, date, numeric)',
    'public.record_cash_sale(uuid, date, text, text, numeric, uuid, numeric)',
    'public.record_cash_transfer(uuid, date, uuid, uuid, numeric, text)',
    'public.record_equity_event(uuid, date, text, numeric, text, text)',
    'public.record_expense(uuid, date, text, text, numeric, text, uuid, text)',
    'public.record_fixed_asset(uuid, text, text, date, numeric, numeric, integer, text)',
    'public.reverse_journal(uuid, date, text)',
    'public.unmatch_bank_statement_line(uuid)',
    'public.customer_statement(uuid, uuid, date, date)',
    'public.customer_statement_opening(uuid, uuid, date)',
    'public.ensure_default_chart(uuid)',
    'public.create_product(uuid, text, text, text, numeric, numeric, boolean)',
    'public.post_stock_movement(uuid, uuid, date, text, numeric, numeric, text)',
    'public.create_cash_sale(uuid, date, text, text, numeric, uuid, numeric)',
    'public.post_cash_sale(uuid)',
    'public.create_expense(uuid, date, text, text, numeric, text, uuid, text)',
    'public.post_expense(uuid)',
    'public.create_cash_transfer(uuid, date, uuid, uuid, numeric, text)',
    'public.post_cash_transfer(uuid)',
    'public.create_equity_event(uuid, date, text, numeric, text, text)',
    'public.post_equity_event(uuid)',
    'public.create_fixed_asset(uuid, text, text, date, numeric, numeric, integer)',
    'public.post_fixed_asset(uuid, text)',
    'public.post_daily_closing(uuid, date, numeric, text)',
    'public.add_bank_statement_line(uuid, uuid, date, text, numeric)',
    'public.match_bank_statement_line(uuid, uuid)',
    'public.cash_flow_statement(uuid, date, date)'
  ] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
  END LOOP;
END;
$$;

-- Signed-out callers cannot run application functions. Existing signed-in access is kept.
DO $$
DECLARE
  f regprocedure;
  v_service boolean;
BEGIN
  FOR f IN
    SELECT p.oid::regprocedure FROM pg_proc p
    WHERE p.pronamespace = 'public'::regnamespace
      AND p.prosecdef
      AND p.prorettype <> 'trigger'::regtype
      AND has_function_privilege('anon', p.oid, 'EXECUTE')
      AND has_function_privilege('authenticated', p.oid, 'EXECUTE')
      AND NOT EXISTS (SELECT 1 FROM pg_depend d WHERE d.objid = p.oid AND d.deptype = 'e')
  LOOP
    v_service := has_function_privilege('service_role', f, 'EXECUTE');
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
    IF v_service THEN EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', f); END IF;
  END LOOP;
END;
$$;

INSERT INTO public.schema_migrations (version)
VALUES ('202612280028_document_corrections')
ON CONFLICT (version) DO NOTHING;
