-- Phase 3 AP remediation security, grants, and posted-document guards.

ALTER TABLE public.supplier_credit_allocations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.purchase_requisition_conversions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.supplier_credit_allocations FROM PUBLIC, anon;
REVOKE ALL ON public.purchase_requisition_conversions FROM PUBLIC, anon;
GRANT SELECT ON public.supplier_credit_allocations TO authenticated;
GRANT SELECT ON public.purchase_requisition_conversions TO authenticated;

CREATE POLICY supplier_credit_allocations_select ON public.supplier_credit_allocations FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ap.payment.allocate') OR public.has_permission(company_id, 'ap.report.read'));
CREATE POLICY purchase_requisition_conversions_select ON public.purchase_requisition_conversions FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ap.po.create') OR public.has_permission(company_id, 'ap.requisition.approve'));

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
  IF TG_TABLE_NAME = 'supplier_bills' AND OLD.status IN ('posted', 'partially_paid', 'paid', 'overdue', 'voided', 'reversed') THEN
    IF NEW.total <> OLD.total OR NEW.supplier_id <> OLD.supplier_id OR NEW.journal_id IS DISTINCT FROM OLD.journal_id
       OR NEW.supplier_invoice_number <> OLD.supplier_invoice_number
       OR NEW.currency <> OLD.currency OR NEW.exchange_rate <> OLD.exchange_rate
       OR NEW.supplier_invoice_date <> OLD.supplier_invoice_date THEN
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
  IF TG_TABLE_NAME = 'supplier_adjustments' AND OLD.status IN ('posted', 'reversed') THEN
    IF NEW.total <> OLD.total OR NEW.supplier_id <> OLD.supplier_id OR NEW.journal_id IS DISTINCT FROM OLD.journal_id
       OR NEW.tax_total <> OLD.tax_total OR NEW.subtotal <> OLD.subtotal THEN
      RAISE EXCEPTION 'posted supplier adjustments are immutable';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS supplier_adjustments_posted_guard ON public.supplier_adjustments;
CREATE TRIGGER supplier_adjustments_posted_guard
  BEFORE UPDATE OR DELETE ON public.supplier_adjustments
  FOR EACH ROW EXECUTE FUNCTION public.guard_posted_ap_document();

REVOKE ALL ON FUNCTION public.ap_adjustment_amounts(numeric, numeric, text) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ap_credit_exposure(uuid) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.assert_supplier_credit(uuid, uuid, numeric, boolean, text) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ap_refresh_requisition_conversion(uuid) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ap_bill_open_as_of(uuid, date) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.guard_posted_ap_document() FROM PUBLIC, anon;

REVOKE ALL ON FUNCTION public.create_supplier_adjustment(uuid, uuid, text, date, jsonb, uuid, text, numeric, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.post_supplier_bill_result(uuid, text, boolean, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.create_purchase_order(uuid, uuid, date, jsonb, text, numeric, uuid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.ap_aging(uuid, date) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.create_supplier_adjustment(uuid, uuid, text, date, jsonb, uuid, text, numeric, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.post_supplier_adjustment_result(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.allocate_supplier_credit_result(uuid, uuid, numeric, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reverse_supplier_adjustment_result(uuid, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.post_supplier_bill_result(uuid, text, boolean, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reverse_supplier_bill_result(uuid, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_purchase_order(uuid, uuid, date, jsonb, text, numeric, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.convert_purchase_requisition_result(uuid, uuid, date, jsonb, text, text, numeric) TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_purchase_requisition(uuid, jsonb, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.submit_purchase_order(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_purchase_order(uuid, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.cancel_purchase_order(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.allocate_supplier_payment_result(uuid, uuid, numeric, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.unallocate_supplier_payment(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ap_aging(uuid, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reverse_supplier_opening_balances_result(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reverse_goods_received_note_result(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.unallocate_supplier_payment_result(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.reverse_supplier_payment_result(uuid, text) TO authenticated;

INSERT INTO public.schema_migrations (version)
VALUES ('202612230020_phase3_ap_remediation_security')
ON CONFLICT (version) DO NOTHING;
