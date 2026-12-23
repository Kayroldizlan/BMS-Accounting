-- Phase 2 RLS, company ownership checks, and immutability for posted AR documents.

CREATE OR REPLACE FUNCTION public.guard_ar_company_pair()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF TG_TABLE_NAME IN ('customer_contacts', 'customer_addresses', 'customer_notes', 'customer_credit_limits', 'customer_payment_terms') THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.customers c
      WHERE c.id = NEW.customer_id AND c.company_id = NEW.company_id
    ) THEN
      RAISE EXCEPTION 'customer record must belong to the same company';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER customer_contacts_company BEFORE INSERT OR UPDATE ON public.customer_contacts
  FOR EACH ROW EXECUTE FUNCTION public.guard_ar_company_pair();
CREATE TRIGGER customer_addresses_company BEFORE INSERT OR UPDATE ON public.customer_addresses
  FOR EACH ROW EXECUTE FUNCTION public.guard_ar_company_pair();
CREATE TRIGGER customer_notes_company BEFORE INSERT OR UPDATE ON public.customer_notes
  FOR EACH ROW EXECUTE FUNCTION public.guard_ar_company_pair();
CREATE TRIGGER customer_credit_limits_company BEFORE INSERT OR UPDATE ON public.customer_credit_limits
  FOR EACH ROW EXECUTE FUNCTION public.guard_ar_company_pair();
CREATE TRIGGER customer_payment_terms_company BEFORE INSERT OR UPDATE ON public.customer_payment_terms
  FOR EACH ROW EXECUTE FUNCTION public.guard_ar_company_pair();

CREATE OR REPLACE FUNCTION public.guard_customer_delete()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.sales_invoices WHERE customer_id = OLD.id)
     OR EXISTS (SELECT 1 FROM public.sales_quotations WHERE customer_id = OLD.id)
     OR EXISTS (SELECT 1 FROM public.sales_orders WHERE customer_id = OLD.id)
     OR EXISTS (SELECT 1 FROM public.customer_receipts WHERE customer_id = OLD.id)
     OR EXISTS (SELECT 1 FROM public.sales_credit_notes WHERE customer_id = OLD.id)
     OR EXISTS (SELECT 1 FROM public.sales_debit_notes WHERE customer_id = OLD.id) THEN
    RAISE EXCEPTION 'customer with financial transactions cannot be deleted';
  END IF;
  RETURN OLD;
END;
$$;

CREATE TRIGGER customers_no_delete
  BEFORE DELETE ON public.customers
  FOR EACH ROW EXECUTE FUNCTION public.guard_customer_delete();

CREATE OR REPLACE FUNCTION public.guard_posted_ar_document()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF OLD.status IN ('posted', 'partially_paid', 'paid', 'overdue', 'credited') THEN
      RAISE EXCEPTION 'posted financial documents cannot be deleted';
    END IF;
    RETURN OLD;
  END IF;

  IF OLD.status IN ('posted', 'partially_paid', 'paid', 'overdue', 'credited', 'cancelled') THEN
    IF TG_TABLE_NAME = 'sales_invoices' THEN
      IF NEW.total <> OLD.total
         OR NEW.subtotal <> OLD.subtotal
         OR NEW.tax_total <> OLD.tax_total
         OR NEW.customer_id <> OLD.customer_id
         OR NEW.company_id <> OLD.company_id
         OR NEW.invoice_number IS DISTINCT FROM OLD.invoice_number
         OR NEW.invoice_date <> OLD.invoice_date
         OR NEW.currency <> OLD.currency
         OR NEW.exchange_rate <> OLD.exchange_rate
         OR NEW.journal_id IS DISTINCT FROM OLD.journal_id THEN
        RAISE EXCEPTION 'posted invoices are immutable';
      END IF;
      RETURN NEW;
    END IF;
    IF NEW.status = OLD.status AND NEW.journal_id IS NOT DISTINCT FROM OLD.journal_id THEN
      IF TG_TABLE_NAME = 'customer_receipts' AND NEW.unallocated_amount IS DISTINCT FROM OLD.unallocated_amount THEN
        RETURN NEW;
      END IF;
      IF TG_TABLE_NAME = 'sales_debit_notes' AND NEW.outstanding_amount IS DISTINCT FROM OLD.outstanding_amount THEN
        RETURN NEW;
      END IF;
    END IF;
    IF NEW.status = 'cancelled' AND OLD.status = 'posted' AND TG_TABLE_NAME = 'customer_receipts' THEN
      RETURN NEW;
    END IF;
    IF NEW.status <> OLD.status OR NEW.total IS DISTINCT FROM OLD.total THEN
      RAISE EXCEPTION 'posted financial documents are immutable';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER sales_invoices_guard
  BEFORE UPDATE OR DELETE ON public.sales_invoices
  FOR EACH ROW EXECUTE FUNCTION public.guard_posted_ar_document();
CREATE TRIGGER sales_credit_notes_guard
  BEFORE UPDATE OR DELETE ON public.sales_credit_notes
  FOR EACH ROW EXECUTE FUNCTION public.guard_posted_ar_document();
CREATE TRIGGER sales_debit_notes_guard
  BEFORE UPDATE OR DELETE ON public.sales_debit_notes
  FOR EACH ROW EXECUTE FUNCTION public.guard_posted_ar_document();
CREATE TRIGGER customer_receipts_guard
  BEFORE UPDATE OR DELETE ON public.customer_receipts
  FOR EACH ROW EXECUTE FUNCTION public.guard_posted_ar_document();
CREATE TRIGGER customer_refunds_guard
  BEFORE UPDATE OR DELETE ON public.customer_refunds
  FOR EACH ROW EXECUTE FUNCTION public.guard_posted_ar_document();

CREATE OR REPLACE FUNCTION public.guard_opening_batch()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF TG_OP = 'DELETE' AND OLD.status = 'posted' THEN
    RAISE EXCEPTION 'posted customer opening balances cannot be deleted';
  END IF;
  IF TG_OP = 'UPDATE' AND OLD.status = 'posted' THEN
    RAISE EXCEPTION 'posted customer opening balances cannot be modified';
  END IF;
  RETURN COALESCE(NEW, OLD);
END;
$$;

CREATE TRIGGER customer_opening_batches_guard
  BEFORE UPDATE OR DELETE ON public.customer_opening_batches
  FOR EACH ROW EXECUTE FUNCTION public.guard_opening_batch();

DO $$
DECLARE
  t text;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'payment_terms', 'tax_codes', 'ar_settings', 'customers', 'customer_contacts', 'customer_addresses',
    'customer_payment_terms', 'customer_credit_limits', 'customer_notes', 'sales_quotations',
    'sales_quotation_lines', 'sales_quotation_revisions', 'sales_orders', 'sales_order_lines',
    'sales_invoices', 'sales_invoice_lines', 'sales_invoice_adjustments', 'sales_invoice_events',
    'sales_credit_notes', 'sales_credit_note_lines', 'sales_debit_notes', 'sales_debit_note_lines',
    'customer_receipts', 'customer_receipt_allocations', 'customer_refunds', 'customer_refund_allocations',
    'customer_opening_batches', 'customer_opening_items', 'ar_myinvois_submissions', 'ar_myinvois_attempts'
  ]
  LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon', t);
    EXECUTE format('GRANT SELECT ON public.%I TO authenticated', t);
  END LOOP;
END;
$$;

GRANT INSERT, UPDATE ON public.payment_terms, public.tax_codes, public.ar_settings, public.customer_notes TO authenticated;

CREATE POLICY payment_terms_select ON public.payment_terms FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.customer.read'));
CREATE POLICY payment_terms_write ON public.payment_terms FOR ALL TO authenticated
  USING (public.has_permission(company_id, 'settings.manage'))
  WITH CHECK (public.has_permission(company_id, 'settings.manage'));
CREATE POLICY tax_codes_select ON public.tax_codes FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.customer.read') OR public.has_permission(company_id, 'ar.invoice.create'));
CREATE POLICY tax_codes_write ON public.tax_codes FOR ALL TO authenticated
  USING (public.has_permission(company_id, 'settings.manage'))
  WITH CHECK (public.has_permission(company_id, 'settings.manage'));
CREATE POLICY ar_settings_select ON public.ar_settings FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.invoice.create') OR public.has_permission(company_id, 'settings.manage'));
CREATE POLICY ar_settings_update ON public.ar_settings FOR UPDATE TO authenticated
  USING (public.has_permission(company_id, 'settings.manage'))
  WITH CHECK (public.has_permission(company_id, 'settings.manage'));

CREATE POLICY customers_select ON public.customers FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.customer.read'));
CREATE POLICY customers_delete ON public.customers FOR DELETE TO authenticated
  USING (public.has_permission(company_id, 'ar.customer.update'));

CREATE POLICY customer_contacts_select ON public.customer_contacts FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.customer.read'));
CREATE POLICY customer_addresses_select ON public.customer_addresses FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.customer.read'));
CREATE POLICY customer_payment_terms_select ON public.customer_payment_terms FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.customer.read'));
CREATE POLICY customer_credit_limits_select ON public.customer_credit_limits FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.customer.read'));
CREATE POLICY customer_notes_select ON public.customer_notes FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.customer.read'));
CREATE POLICY customer_notes_insert ON public.customer_notes FOR INSERT TO authenticated
  WITH CHECK (public.has_permission(company_id, 'ar.customer.update'));

CREATE POLICY quotations_select ON public.sales_quotations FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.quotation.create') OR public.has_permission(company_id, 'ar.quotation.approve'));
CREATE POLICY quotation_lines_select ON public.sales_quotation_lines FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.quotation.create') OR public.has_permission(company_id, 'ar.quotation.approve'));
CREATE POLICY quotation_revisions_select ON public.sales_quotation_revisions FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.quotation.create') OR public.has_permission(company_id, 'ar.quotation.approve'));

CREATE POLICY orders_select ON public.sales_orders FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.order.create') OR public.has_permission(company_id, 'ar.invoice.create'));
CREATE POLICY order_lines_select ON public.sales_order_lines FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.order.create') OR public.has_permission(company_id, 'ar.invoice.create'));

CREATE POLICY invoices_select ON public.sales_invoices FOR SELECT TO authenticated
  USING (
    public.has_permission(company_id, 'ar.invoice.create')
    OR public.has_permission(company_id, 'ar.invoice.post')
    OR public.has_permission(company_id, 'ar.statement.read')
  );
CREATE POLICY invoice_lines_select ON public.sales_invoice_lines FOR SELECT TO authenticated
  USING (
    public.has_permission(company_id, 'ar.invoice.create')
    OR public.has_permission(company_id, 'ar.invoice.post')
    OR public.has_permission(company_id, 'ar.statement.read')
  );
CREATE POLICY invoice_adjustments_select ON public.sales_invoice_adjustments FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.statement.read') OR public.has_permission(company_id, 'ar.invoice.create'));
CREATE POLICY invoice_events_select ON public.sales_invoice_events FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.invoice.create') OR public.has_permission(company_id, 'ar.statement.read'));

CREATE POLICY credit_notes_select ON public.sales_credit_notes FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.credit_note.create') OR public.has_permission(company_id, 'ar.statement.read'));
CREATE POLICY credit_note_lines_select ON public.sales_credit_note_lines FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.credit_note.create') OR public.has_permission(company_id, 'ar.statement.read'));
CREATE POLICY debit_notes_select ON public.sales_debit_notes FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.debit_note.create') OR public.has_permission(company_id, 'ar.statement.read'));
CREATE POLICY debit_note_lines_select ON public.sales_debit_note_lines FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.debit_note.create') OR public.has_permission(company_id, 'ar.statement.read'));

CREATE POLICY receipts_select ON public.customer_receipts FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.receipt.create') OR public.has_permission(company_id, 'ar.statement.read'));
CREATE POLICY receipt_allocations_select ON public.customer_receipt_allocations FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.receipt.allocate') OR public.has_permission(company_id, 'ar.statement.read'));
CREATE POLICY refunds_select ON public.customer_refunds FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.receipt.refund') OR public.has_permission(company_id, 'ar.statement.read'));
CREATE POLICY refund_allocations_select ON public.customer_refund_allocations FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.receipt.refund') OR public.has_permission(company_id, 'ar.statement.read'));

CREATE POLICY opening_batches_select ON public.customer_opening_batches FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'opening_balance.post') OR public.has_permission(company_id, 'ar.statement.read'));
CREATE POLICY opening_items_select ON public.customer_opening_items FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'opening_balance.post') OR public.has_permission(company_id, 'ar.statement.read'));

CREATE POLICY ar_myinvois_select ON public.ar_myinvois_submissions FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.myinvois.submit') OR public.has_permission(company_id, 'einvoice.read'));
CREATE POLICY ar_myinvois_attempts_select ON public.ar_myinvois_attempts FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ar.myinvois.submit') OR public.has_permission(company_id, 'einvoice.read'));

INSERT INTO public.schema_migrations (version)
VALUES ('202612230011_phase2_ar_security')
ON CONFLICT (version) DO NOTHING;
