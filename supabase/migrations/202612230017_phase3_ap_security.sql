-- Phase 3 RLS, posted-document guards, and AP reversal posting.

CREATE OR REPLACE FUNCTION public.ap_reverse_posted_journal(
  p_journal_id uuid,
  p_permission text,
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
  IF NOT FOUND THEN RAISE EXCEPTION 'journal not found'; END IF;
  PERFORM public.require_permission(v_original.company_id, p_permission);
  IF v_original.status <> 'posted' THEN
    RAISE EXCEPTION 'only a posted journal can be reversed';
  END IF;
  INSERT INTO public.journal_entries (
    company_id, journal_date, description, source_type, source_id, status, reversal_of_id, created_by
  ) VALUES (
    v_original.company_id, v_original.journal_date, 'Reversal: ' || trim(p_reason), 'reversal', v_original.id, 'draft', v_original.id, auth.uid()
  ) RETURNING id INTO v_reversal_id;
  INSERT INTO public.journal_lines (company_id, journal_id, line_number, account_id, description, debit, credit)
  SELECT company_id, v_reversal_id, line_number, account_id, description, credit, debit
  FROM public.journal_lines WHERE journal_id = v_original.id ORDER BY line_number;
  PERFORM public.post_journal_authorized(v_reversal_id, p_permission, 'reversal');
  UPDATE public.journal_entries SET status = 'reversed' WHERE id = v_original.id AND status = 'posted';
  RETURN v_reversal_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.unallocate_supplier_payment(p_allocation_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_alloc public.supplier_payment_allocations%ROWTYPE;
BEGIN
  SELECT * INTO v_alloc FROM public.supplier_payment_allocations WHERE id = p_allocation_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'allocation not found'; END IF;
  PERFORM public.require_permission(v_alloc.company_id, 'ap.payment.allocate');
  IF v_alloc.status <> 'posted' THEN RAISE EXCEPTION 'allocation is already reversed'; END IF;
  PERFORM 1 FROM public.supplier_payments WHERE id = v_alloc.payment_id FOR UPDATE;
  IF v_alloc.bill_id IS NOT NULL THEN
    PERFORM 1 FROM public.supplier_bills WHERE id = v_alloc.bill_id FOR UPDATE;
  END IF;
  PERFORM public.ap_reverse_posted_journal(v_alloc.journal_id, 'ap.payment.allocate', 'supplier payment unallocation');
  UPDATE public.supplier_payment_allocations SET status = 'unallocated' WHERE id = p_allocation_id;
  UPDATE public.supplier_payments SET unallocated_amount = unallocated_amount + v_alloc.amount WHERE id = v_alloc.payment_id;
  IF v_alloc.bill_id IS NOT NULL THEN
    UPDATE public.supplier_bills
    SET outstanding_amount = outstanding_amount + v_alloc.amount,
        status = CASE WHEN outstanding_amount + v_alloc.amount = total THEN 'posted' ELSE 'partially_paid' END
    WHERE id = v_alloc.bill_id;
  END IF;
  PERFORM public.write_audit(
    v_alloc.company_id, 'supplier_payment.unallocated', 'supplier_payment_allocation', p_allocation_id::text, NULL,
    jsonb_build_object('amount', v_alloc.amount)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.reverse_supplier_payment(p_payment_id uuid, p_reason text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_payment public.supplier_payments%ROWTYPE;
  v_alloc record;
BEGIN
  SELECT * INTO v_payment FROM public.supplier_payments WHERE id = p_payment_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'supplier payment not found'; END IF;
  PERFORM public.require_permission(v_payment.company_id, 'ap.payment.reverse');
  IF v_payment.status <> 'posted' THEN RAISE EXCEPTION 'only a posted payment can be reversed'; END IF;
  IF p_reason IS NULL OR length(trim(p_reason)) = 0 THEN RAISE EXCEPTION 'payment reversal reason is required'; END IF;
  FOR v_alloc IN
    SELECT id FROM public.supplier_payment_allocations WHERE payment_id = p_payment_id AND status = 'posted'
  LOOP
    PERFORM public.unallocate_supplier_payment(v_alloc.id);
  END LOOP;
  PERFORM public.ap_reverse_posted_journal(v_payment.journal_id, 'ap.payment.reverse', trim(p_reason));
  UPDATE public.supplier_payments SET status = 'reversed', unallocated_amount = 0 WHERE id = p_payment_id;
  PERFORM public.write_audit(
    v_payment.company_id, 'supplier_payment.reversed', 'supplier_payment', p_payment_id::text, NULL,
    jsonb_build_object('reason', trim(p_reason))
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.guard_posted_ap_document()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF OLD.status IN ('posted', 'partially_paid', 'paid', 'reversed') THEN
      RAISE EXCEPTION 'posted financial documents cannot be deleted';
    END IF;
    RETURN OLD;
  END IF;
  IF TG_TABLE_NAME = 'supplier_bills' AND OLD.status IN ('posted', 'partially_paid', 'paid', 'overdue', 'voided') THEN
    IF NEW.total <> OLD.total OR NEW.supplier_id <> OLD.supplier_id OR NEW.journal_id IS DISTINCT FROM OLD.journal_id
       OR NEW.supplier_invoice_number <> OLD.supplier_invoice_number THEN
      RAISE EXCEPTION 'posted supplier bills are immutable';
    END IF;
  END IF;
  IF TG_TABLE_NAME = 'supplier_payments' AND OLD.status IN ('posted', 'reversed') THEN
    IF NEW.amount <> OLD.amount OR NEW.supplier_id <> OLD.supplier_id OR NEW.journal_id IS DISTINCT FROM OLD.journal_id THEN
      RAISE EXCEPTION 'posted supplier payments are immutable';
    END IF;
  END IF;
  IF TG_TABLE_NAME = 'goods_received_notes' AND OLD.status IN ('posted', 'reversed') THEN
    IF NEW.purchase_order_id <> OLD.purchase_order_id OR NEW.receipt_date <> OLD.receipt_date THEN
      RAISE EXCEPTION 'posted goods received notes are immutable';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER supplier_bills_posted_guard
  BEFORE UPDATE OR DELETE ON public.supplier_bills
  FOR EACH ROW EXECUTE FUNCTION public.guard_posted_ap_document();
CREATE TRIGGER supplier_payments_posted_guard
  BEFORE UPDATE OR DELETE ON public.supplier_payments
  FOR EACH ROW EXECUTE FUNCTION public.guard_posted_ap_document();
CREATE TRIGGER goods_received_notes_posted_guard
  BEFORE UPDATE OR DELETE ON public.goods_received_notes
  FOR EACH ROW EXECUTE FUNCTION public.guard_posted_ap_document();

CREATE OR REPLACE FUNCTION public.guard_supplier_delete()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.supplier_bills WHERE supplier_id = OLD.id)
     OR EXISTS (SELECT 1 FROM public.purchase_orders WHERE supplier_id = OLD.id)
     OR EXISTS (SELECT 1 FROM public.supplier_payments WHERE supplier_id = OLD.id) THEN
    RAISE EXCEPTION 'supplier with financial transactions cannot be deleted';
  END IF;
  RETURN OLD;
END;
$$;

CREATE TRIGGER suppliers_no_delete
  BEFORE DELETE ON public.suppliers
  FOR EACH ROW EXECUTE FUNCTION public.guard_supplier_delete();

DO $$
DECLARE
  v_table text;
BEGIN
  FOREACH v_table IN ARRAY ARRAY[
    'ap_settings', 'ap_approval_rules', 'suppliers', 'supplier_contacts', 'supplier_addresses',
    'supplier_credit_limits', 'supplier_credit_limit_history', 'supplier_bank_accounts',
    'purchase_requisitions', 'purchase_requisition_lines', 'purchase_requisition_approvals',
    'purchase_orders', 'purchase_order_lines', 'purchase_order_approvals',
    'goods_received_notes', 'goods_received_note_lines',
    'supplier_bills', 'supplier_bill_lines', 'supplier_adjustments', 'supplier_adjustment_lines',
    'supplier_payments', 'supplier_payment_allocations',
    'supplier_opening_batches', 'supplier_opening_items'
  ]
  LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', v_table);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon', v_table);
    EXECUTE format('GRANT SELECT ON public.%I TO authenticated', v_table);
  END LOOP;
END;
$$;

CREATE POLICY suppliers_select ON public.suppliers FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ap.supplier.read') OR public.has_permission(company_id, 'ap.report.read'));
CREATE POLICY supplier_contacts_select ON public.supplier_contacts FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ap.supplier.read'));
CREATE POLICY supplier_addresses_select ON public.supplier_addresses FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ap.supplier.read'));
CREATE POLICY supplier_credit_limits_select ON public.supplier_credit_limits FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ap.supplier.read'));
CREATE POLICY supplier_credit_limit_history_select ON public.supplier_credit_limit_history FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ap.supplier.read') OR public.has_permission(company_id, 'audit.read'));
CREATE POLICY supplier_bank_accounts_select ON public.supplier_bank_accounts FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ap.bank_details.read'));
CREATE POLICY ap_settings_select ON public.ap_settings FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ap.settings.manage') OR public.has_permission(company_id, 'ap.report.read'));
CREATE POLICY ap_approval_rules_select ON public.ap_approval_rules FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ap.settings.manage') OR public.has_permission(company_id, 'ap.report.read'));
CREATE POLICY purchase_requisitions_select ON public.purchase_requisitions FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ap.requisition.create') OR public.has_permission(company_id, 'ap.requisition.approve'));
CREATE POLICY purchase_requisition_lines_select ON public.purchase_requisition_lines FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ap.requisition.create') OR public.has_permission(company_id, 'ap.requisition.approve'));
CREATE POLICY purchase_requisition_approvals_select ON public.purchase_requisition_approvals FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ap.requisition.create') OR public.has_permission(company_id, 'ap.requisition.approve'));
CREATE POLICY purchase_orders_select ON public.purchase_orders FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ap.po.create') OR public.has_permission(company_id, 'ap.bill.create'));
CREATE POLICY purchase_order_lines_select ON public.purchase_order_lines FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ap.po.create') OR public.has_permission(company_id, 'ap.bill.create'));
CREATE POLICY purchase_order_approvals_select ON public.purchase_order_approvals FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ap.po.create') OR public.has_permission(company_id, 'ap.po.approve'));
CREATE POLICY goods_received_notes_select ON public.goods_received_notes FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ap.grn.create') OR public.has_permission(company_id, 'ap.grn.post'));
CREATE POLICY goods_received_note_lines_select ON public.goods_received_note_lines FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ap.grn.create') OR public.has_permission(company_id, 'ap.grn.post'));
CREATE POLICY supplier_bills_select ON public.supplier_bills FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ap.bill.create') OR public.has_permission(company_id, 'ap.bill.post') OR public.has_permission(company_id, 'ap.report.read'));
CREATE POLICY supplier_bill_lines_select ON public.supplier_bill_lines FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ap.bill.create') OR public.has_permission(company_id, 'ap.bill.post') OR public.has_permission(company_id, 'ap.report.read'));
CREATE POLICY supplier_adjustments_select ON public.supplier_adjustments FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ap.adjustment.create') OR public.has_permission(company_id, 'ap.report.read'));
CREATE POLICY supplier_adjustment_lines_select ON public.supplier_adjustment_lines FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ap.adjustment.create') OR public.has_permission(company_id, 'ap.report.read'));
CREATE POLICY supplier_payments_select ON public.supplier_payments FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ap.payment.create') OR public.has_permission(company_id, 'ap.payment.post') OR public.has_permission(company_id, 'ap.report.read'));
CREATE POLICY supplier_payment_allocations_select ON public.supplier_payment_allocations FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ap.payment.allocate') OR public.has_permission(company_id, 'ap.report.read'));
CREATE POLICY supplier_opening_batches_select ON public.supplier_opening_batches FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ap.opening_balance.create') OR public.has_permission(company_id, 'ap.report.read'));
CREATE POLICY supplier_opening_items_select ON public.supplier_opening_items FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ap.opening_balance.create') OR public.has_permission(company_id, 'ap.report.read'));

REVOKE ALL ON FUNCTION public.ap_reverse_posted_journal(uuid, text, text) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.guard_posted_ap_document() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.guard_supplier_delete() FROM PUBLIC, anon;

INSERT INTO public.schema_migrations (version)
VALUES ('202612230017_phase3_ap_security')
ON CONFLICT (version) DO NOTHING;
