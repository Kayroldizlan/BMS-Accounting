-- MyInvois queue processing, encrypted signing material, and worker-only result recording.
-- No existing business rows are modified.

ALTER TABLE public.integration_credentials
  ADD COLUMN certificate_ciphertext text,
  ADD COLUMN private_key_ciphertext text,
  ADD COLUMN certificate_expires_at timestamptz,
  ADD COLUMN certificate_subject text,
  ADD COLUMN updated_by uuid REFERENCES public.profiles (id);

ALTER TABLE public.tax_codes
  ADD COLUMN myinvois_tax_type text CHECK (myinvois_tax_type IN ('01', '02', '03', '04', '05', '06'));

ALTER TABLE public.ar_myinvois_submissions
  ADD COLUMN pending_action text CHECK (pending_action IN ('submit', 'poll', 'cancel')),
  ADD COLUMN next_attempt_at timestamptz,
  ADD COLUMN lease_token uuid,
  ADD COLUMN lease_expires_at timestamptz,
  ADD COLUMN retry_count integer NOT NULL DEFAULT 0 CHECK (retry_count >= 0),
  ADD COLUMN code_number text,
  ADD COLUMN document_hash text,
  ADD COLUMN issued_at timestamptz,
  ADD COLUMN dispatched_at timestamptz,
  ADD COLUMN validated_at timestamptz,
  ADD COLUMN cancelled_at timestamptz,
  ADD COLUMN reject_requested_at timestamptz,
  ADD COLUMN status_reason text,
  ADD COLUMN action_reason text,
  ADD COLUMN requested_by uuid REFERENCES public.profiles (id),
  ADD COLUMN updated_at timestamptz NOT NULL DEFAULT now();

CREATE INDEX ar_myinvois_submissions_due_idx ON public.ar_myinvois_submissions (environment, next_attempt_at)
  WHERE pending_action IS NOT NULL;
CREATE INDEX ar_myinvois_submissions_requested_by_idx ON public.ar_myinvois_submissions (requested_by);
CREATE INDEX integration_credentials_updated_by_idx ON public.integration_credentials (updated_by);
CREATE INDEX ar_myinvois_attempts_submission_idx ON public.ar_myinvois_attempts (submission_id, created_at DESC);

ALTER TABLE public.ar_myinvois_attempts
  ADD COLUMN operation text;

CREATE TRIGGER ar_myinvois_attempts_immutable
  BEFORE UPDATE OR DELETE ON public.ar_myinvois_attempts
  FOR EACH ROW EXECUTE FUNCTION public.forbid_mutation();

-- The exact signed XML, kept so a retry resends identical bytes.
CREATE TABLE public.myinvois_payloads (
  submission_id uuid PRIMARY KEY REFERENCES public.ar_myinvois_submissions (id),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  document_xml text NOT NULL,
  document_hash text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX myinvois_payloads_company_idx ON public.myinvois_payloads (company_id);
ALTER TABLE public.myinvois_payloads ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.myinvois_payloads FROM PUBLIC, anon, authenticated;

CREATE TABLE public.myinvois_rejections (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  company_id uuid NOT NULL REFERENCES public.companies (id),
  environment text NOT NULL CHECK (environment IN ('sandbox', 'production')),
  lhdn_uuid text NOT NULL CHECK (lhdn_uuid ~ '^[A-Za-z0-9]{10,40}$'),
  reason text NOT NULL CHECK (char_length(trim(reason)) BETWEEN 1 AND 300),
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'requested', 'failed')),
  internal_id text,
  issuer_name text,
  last_error text,
  retry_count integer NOT NULL DEFAULT 0,
  next_attempt_at timestamptz DEFAULT now(),
  lease_token uuid,
  lease_expires_at timestamptz,
  requested_by uuid NOT NULL REFERENCES public.profiles (id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (company_id, environment, lhdn_uuid)
);
CREATE INDEX myinvois_rejections_due_idx ON public.myinvois_rejections (environment, next_attempt_at) WHERE status = 'pending';
CREATE INDEX myinvois_rejections_requested_by_idx ON public.myinvois_rejections (requested_by);
ALTER TABLE public.myinvois_rejections ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.myinvois_rejections FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.myinvois_rejections TO authenticated;
CREATE POLICY myinvois_rejections_select ON public.myinvois_rejections FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'einvoice.read'));

-- Only the server worker records LHDN results.
REVOKE ALL ON FUNCTION public.record_myinvois_result(uuid, text, text, text, text, text, jsonb) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.myinvois_audit(
  p_company_id uuid, p_actor uuid, p_action text, p_entity_type text, p_entity_id uuid, p_before jsonb, p_after jsonb
) RETURNS void
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  INSERT INTO public.audit_events (company_id, actor_user_id, action, entity_type, entity_id, before_state, after_state)
  VALUES (p_company_id, p_actor, p_action, p_entity_type, p_entity_id::text, p_before, p_after);
$$;

CREATE OR REPLACE FUNCTION public.myinvois_sync_source(p_row public.ar_myinvois_submissions)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF p_row.source_type = 'sales_invoice' THEN
    -- A sandbox result never overwrites a production status.
    IF p_row.environment = 'production' OR NOT EXISTS (
      SELECT 1 FROM public.ar_myinvois_submissions s
      WHERE s.company_id = p_row.company_id AND s.source_type = 'sales_invoice'
        AND s.source_id = p_row.source_id AND s.environment = 'production'
    ) THEN
      UPDATE public.sales_invoices SET myinvois_status = p_row.status WHERE id = p_row.source_id;
    END IF;
  END IF;
  UPDATE public.myinvois_outbox
  SET status = CASE
        WHEN p_row.pending_action IS NOT NULL THEN 'pending'
        WHEN p_row.status IN ('valid', 'cancelled') THEN 'succeeded'
        ELSE 'dead' END,
      attempt_count = p_row.attempt_count,
      next_attempt_at = COALESCE(p_row.next_attempt_at, next_attempt_at),
      last_error = p_row.last_error
  WHERE company_id = p_row.company_id
    AND idempotency_key = p_row.source_type || ':' || p_row.source_id::text || ':' || p_row.environment;
END;
$$;

CREATE OR REPLACE FUNCTION public.queue_myinvois_submission(
  p_company_id uuid,
  p_source_type text,
  p_source_id uuid,
  p_environment text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_status text;
  v_row public.ar_myinvois_submissions%ROWTYPE;
  v_invoice uuid;
  v_keep boolean := false;
  v_previous text;
BEGIN
  PERFORM public.require_permission(p_company_id, 'ar.myinvois.submit');
  IF p_environment IS NULL OR p_environment NOT IN ('sandbox', 'production') THEN
    RAISE EXCEPTION 'MyInvois environment must be sandbox or production';
  END IF;

  IF p_source_type = 'sales_invoice' THEN
    SELECT status INTO v_status FROM public.sales_invoices
    WHERE id = p_source_id AND company_id = p_company_id AND NOT is_opening FOR UPDATE;
    IF v_status IS NULL OR v_status NOT IN ('posted', 'partially_paid', 'paid', 'overdue', 'credited') THEN
      RAISE EXCEPTION 'only a posted invoice can be queued for MyInvois';
    END IF;
  ELSIF p_source_type = 'sales_credit_note' THEN
    SELECT status, invoice_id INTO v_status, v_invoice FROM public.sales_credit_notes
    WHERE id = p_source_id AND company_id = p_company_id FOR UPDATE;
    IF v_status IS DISTINCT FROM 'posted' THEN RAISE EXCEPTION 'only a posted credit note can be queued for MyInvois'; END IF;
  ELSIF p_source_type = 'sales_debit_note' THEN
    SELECT status, invoice_id INTO v_status, v_invoice FROM public.sales_debit_notes
    WHERE id = p_source_id AND company_id = p_company_id FOR UPDATE;
    IF v_status IS DISTINCT FROM 'posted' THEN RAISE EXCEPTION 'only a posted debit note can be queued for MyInvois'; END IF;
  ELSE
    RAISE EXCEPTION 'unsupported MyInvois source type';
  END IF;

  IF p_source_type <> 'sales_invoice' AND NOT EXISTS (
    SELECT 1 FROM public.ar_myinvois_submissions s
    WHERE s.company_id = p_company_id AND s.source_type = 'sales_invoice' AND s.source_id = v_invoice
      AND s.environment = p_environment AND s.status = 'valid'
  ) THEN
    RAISE EXCEPTION 'the original invoice must be valid in MyInvois first';
  END IF;

  SELECT * INTO v_row FROM public.ar_myinvois_submissions
  WHERE company_id = p_company_id AND source_type = p_source_type AND source_id = p_source_id AND environment = p_environment
  FOR UPDATE;

  IF FOUND THEN
    v_previous := v_row.status;
    IF v_row.status IN ('submitted', 'valid') THEN RAISE EXCEPTION 'document is already submitted'; END IF;
    IF v_row.status = 'queued' AND v_row.pending_action IS NOT NULL THEN RETURN v_row.id; END IF;
    -- An unconfirmed dispatch keeps its signed payload so the worker can look it up first.
    v_keep := v_row.status = 'failed' AND v_row.dispatched_at IS NOT NULL AND v_row.lhdn_uuid IS NULL;
    IF NOT v_keep THEN DELETE FROM public.myinvois_payloads WHERE submission_id = v_row.id; END IF;
    UPDATE public.ar_myinvois_submissions SET
      status = 'queued', pending_action = 'submit', next_attempt_at = now(), retry_count = 0,
      lease_token = NULL, lease_expires_at = NULL, last_error = NULL, action_reason = NULL,
      requested_by = auth.uid(), updated_at = now(),
      submission_uid = NULL, lhdn_uuid = NULL, long_id = NULL, validation_url = NULL,
      validated_at = NULL, cancelled_at = NULL, reject_requested_at = NULL, status_reason = NULL,
      code_number = CASE WHEN v_keep THEN code_number END,
      document_hash = CASE WHEN v_keep THEN document_hash END,
      issued_at = CASE WHEN v_keep THEN issued_at END,
      dispatched_at = CASE WHEN v_keep THEN dispatched_at END
    WHERE id = v_row.id RETURNING * INTO v_row;
  ELSE
    INSERT INTO public.ar_myinvois_submissions (
      company_id, source_type, source_id, environment, status, pending_action, next_attempt_at, requested_by
    ) VALUES (p_company_id, p_source_type, p_source_id, p_environment, 'queued', 'submit', now(), auth.uid())
    RETURNING * INTO v_row;
  END IF;

  INSERT INTO public.myinvois_outbox (company_id, environment, operation, idempotency_key, payload, status, next_attempt_at)
  VALUES (
    p_company_id, p_environment, 'submit_documents',
    p_source_type || ':' || p_source_id::text || ':' || p_environment,
    jsonb_build_object('source_type', p_source_type, 'source_id', p_source_id, 'submission_id', v_row.id),
    'pending', now()
  )
  ON CONFLICT (company_id, idempotency_key) DO UPDATE SET payload = EXCLUDED.payload;

  PERFORM public.myinvois_sync_source(v_row);
  PERFORM public.write_audit(p_company_id, 'myinvois.queued', 'ar_myinvois_submission', v_row.id::text,
    CASE WHEN v_previous IS NULL THEN NULL ELSE jsonb_build_object('status', v_previous) END,
    jsonb_build_object('status', 'queued', 'environment', p_environment, 'source_type', p_source_type, 'source_id', p_source_id));
  RETURN v_row.id;
END;
$$;

CREATE OR REPLACE FUNCTION public.request_myinvois_action(p_submission_id uuid, p_action text, p_reason text DEFAULT NULL)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_row public.ar_myinvois_submissions%ROWTYPE;
  v_reason text := NULLIF(trim(p_reason), '');
BEGIN
  SELECT * INTO v_row FROM public.ar_myinvois_submissions WHERE id = p_submission_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'MyInvois submission not found'; END IF;

  IF p_action = 'retry' THEN
    PERFORM public.require_permission(v_row.company_id, 'ar.myinvois.submit');
    IF v_row.status NOT IN ('failed', 'invalid', 'cancelled') AND NOT (v_row.status = 'queued' AND v_row.pending_action IS NULL) THEN
      RAISE EXCEPTION 'only a failed, invalid, or cancelled MyInvois document can be retried';
    END IF;
    RETURN public.queue_myinvois_submission(v_row.company_id, v_row.source_type, v_row.source_id, v_row.environment);
  END IF;
  IF p_action NOT IN ('refresh', 'cancel') OR p_action IS NULL THEN RAISE EXCEPTION 'unsupported MyInvois action'; END IF;
  PERFORM public.require_permission(v_row.company_id, CASE WHEN p_action = 'cancel' THEN 'einvoice.cancel' ELSE 'ar.myinvois.submit' END);
  SELECT * INTO v_row FROM public.ar_myinvois_submissions WHERE id = p_submission_id FOR UPDATE;
  IF p_action = 'refresh' THEN
    PERFORM public.require_permission(v_row.company_id, 'ar.myinvois.submit');
    IF v_row.status NOT IN ('submitted', 'valid') OR v_row.submission_uid IS NULL THEN
      RAISE EXCEPTION 'only a submitted or valid MyInvois document can be refreshed';
    END IF;
    IF v_row.pending_action = 'cancel' THEN RAISE EXCEPTION 'a MyInvois cancellation is already pending'; END IF;
    IF v_row.lease_expires_at > now() THEN RETURN v_row.id; END IF;
    UPDATE public.ar_myinvois_submissions
    SET pending_action = 'poll', next_attempt_at = now(), retry_count = 0, requested_by = auth.uid(), updated_at = now()
    WHERE id = v_row.id RETURNING * INTO v_row;
  ELSIF p_action = 'cancel' THEN
    PERFORM public.require_permission(v_row.company_id, 'einvoice.cancel');
    IF v_row.status <> 'valid' OR v_row.lhdn_uuid IS NULL THEN
      RAISE EXCEPTION 'only a valid MyInvois document can be cancelled';
    END IF;
    IF v_reason IS NULL OR char_length(v_reason) > 300 THEN
      RAISE EXCEPTION 'a MyInvois reason of up to 300 characters is required';
    END IF;
    IF v_row.validated_at IS NOT NULL AND v_row.validated_at < now() - interval '72 hours' THEN
      RAISE EXCEPTION 'the 72-hour MyInvois cancellation window has passed';
    END IF;
    IF v_row.pending_action = 'cancel' THEN RETURN v_row.id; END IF;
    IF v_row.lease_expires_at > now() THEN RAISE EXCEPTION 'this MyInvois document is being processed'; END IF;
    UPDATE public.ar_myinvois_submissions
    SET pending_action = 'cancel', next_attempt_at = now(), retry_count = 0, action_reason = v_reason,
        last_error = NULL, requested_by = auth.uid(), updated_at = now()
    WHERE id = v_row.id RETURNING * INTO v_row;
  END IF;

  PERFORM public.myinvois_sync_source(v_row);
  PERFORM public.write_audit(v_row.company_id, 'myinvois.' || p_action || '_requested', 'ar_myinvois_submission', v_row.id::text,
    jsonb_build_object('status', v_row.status), jsonb_build_object('pending_action', v_row.pending_action, 'reason', v_reason));
  RETURN v_row.id;
END;
$$;

CREATE OR REPLACE FUNCTION public.request_myinvois_rejection(p_company_id uuid, p_environment text, p_uuid text, p_reason text)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_row public.myinvois_rejections%ROWTYPE;
  v_uuid text := upper(trim(COALESCE(p_uuid, '')));
  v_reason text := trim(COALESCE(p_reason, ''));
BEGIN
  PERFORM public.require_permission(p_company_id, 'einvoice.cancel');
  IF p_environment IS NULL OR p_environment NOT IN ('sandbox', 'production') THEN
    RAISE EXCEPTION 'MyInvois environment must be sandbox or production';
  END IF;
  IF v_uuid !~ '^[A-Z0-9]{10,40}$' THEN RAISE EXCEPTION 'MyInvois document UUID is invalid'; END IF;
  IF v_reason = '' OR char_length(v_reason) > 300 THEN
    RAISE EXCEPTION 'a MyInvois reason of up to 300 characters is required';
  END IF;
  IF EXISTS (SELECT 1 FROM public.ar_myinvois_submissions WHERE company_id = p_company_id AND lhdn_uuid = v_uuid) THEN
    RAISE EXCEPTION 'only a received MyInvois document can be rejected';
  END IF;
  SELECT * INTO v_row FROM public.myinvois_rejections
  WHERE company_id = p_company_id AND environment = p_environment AND lhdn_uuid = v_uuid FOR UPDATE;
  IF FOUND THEN
    IF v_row.status = 'pending' THEN RETURN v_row.id; END IF;
    IF v_row.status = 'requested' THEN RAISE EXCEPTION 'this MyInvois document was already rejected'; END IF;
    UPDATE public.myinvois_rejections SET status = 'pending', reason = v_reason, last_error = NULL, retry_count = 0,
      next_attempt_at = now(), lease_token = NULL, lease_expires_at = NULL, requested_by = auth.uid(), updated_at = now()
    WHERE id = v_row.id;
  ELSE
    INSERT INTO public.myinvois_rejections (company_id, environment, lhdn_uuid, reason, requested_by)
    VALUES (p_company_id, p_environment, v_uuid, v_reason, auth.uid()) RETURNING * INTO v_row;
  END IF;
  PERFORM public.write_audit(p_company_id, 'myinvois.rejection_requested', 'myinvois_rejection', v_row.id::text, NULL,
    jsonb_build_object('uuid', v_uuid, 'reason', v_reason, 'environment', p_environment));
  RETURN v_row.id;
END;
$$;

-- The single MyInvois tax type used by an invoice's taxed lines, if there is exactly one.
CREATE OR REPLACE FUNCTION public.myinvois_invoice_tax_type(p_invoice_id uuid)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT CASE WHEN count(DISTINCT COALESCE(t.myinvois_tax_type, '')) = 1 THEN max(t.myinvois_tax_type) END
  FROM public.sales_invoice_lines l LEFT JOIN public.tax_codes t ON t.id = l.tax_code_id
  WHERE l.invoice_id = p_invoice_id AND l.tax_amount > 0;
$$;

CREATE OR REPLACE FUNCTION public.set_myinvois_tax_type(p_tax_code_id uuid, p_tax_type text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_code public.tax_codes%ROWTYPE;
  v_type text := NULLIF(trim(p_tax_type), '');
BEGIN
  SELECT * INTO v_code FROM public.tax_codes WHERE id = p_tax_code_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'tax code not found'; END IF;
  PERFORM public.require_permission(v_code.company_id, 'settings.manage');
  IF v_type IS NOT NULL AND v_type NOT IN ('01', '02', '03', '04', '05', '06') THEN
    RAISE EXCEPTION 'MyInvois tax type must be 01 to 06';
  END IF;
  IF v_type = '06' AND v_code.rate > 0 THEN RAISE EXCEPTION 'a taxed code cannot use MyInvois tax type 06'; END IF;
  UPDATE public.tax_codes SET myinvois_tax_type = v_type WHERE id = p_tax_code_id;
  PERFORM public.write_audit(v_code.company_id, 'myinvois.tax_type_updated', 'tax_code', p_tax_code_id::text,
    jsonb_build_object('myinvois_tax_type', v_code.myinvois_tax_type), jsonb_build_object('myinvois_tax_type', v_type));
END;
$$;

-- Source data for one document. Numeric values are text so no precision is lost.
CREATE OR REPLACE FUNCTION public.myinvois_source_document(p_company_id uuid, p_source_type text, p_source_id uuid, p_environment text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_doc jsonb;
  v_lines jsonb;
  v_customer uuid;
  v_invoice uuid;
  v_settings public.ar_settings%ROWTYPE;
  v_note_tax text;
BEGIN
  SELECT * INTO v_settings FROM public.ar_settings WHERE company_id = p_company_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'receivable account mapping is missing'; END IF;

  IF p_source_type = 'sales_invoice' THEN
    SELECT i.customer_id, jsonb_build_object('number', i.invoice_number, 'currency', i.currency,
      'exchange_rate', i.exchange_rate::text, 'price_mode', i.price_mode, 'subtotal', i.subtotal::text,
      'tax_total', i.tax_total::text, 'total', i.total::text)
    INTO v_customer, v_doc FROM public.sales_invoices i
    WHERE i.id = p_source_id AND i.company_id = p_company_id
      AND i.status IN ('posted', 'partially_paid', 'paid', 'overdue', 'credited');
    SELECT jsonb_agg(jsonb_build_object('description', l.description, 'quantity', l.quantity::text,
      'unit_price', l.unit_price::text, 'net', l.line_net::text, 'tax', l.tax_amount::text,
      'tax_rate', l.tax_rate::text, 'tax_type', t.myinvois_tax_type,
      'classification', COALESCE(NULLIF(l.classification_code, ''), v_settings.default_classification_code)) ORDER BY l.line_number)
    INTO v_lines FROM public.sales_invoice_lines l LEFT JOIN public.tax_codes t ON t.id = l.tax_code_id
    WHERE l.invoice_id = p_source_id;
  ELSIF p_source_type = 'sales_credit_note' THEN
    SELECT n.customer_id, n.invoice_id, jsonb_build_object('number', n.credit_note_number, 'currency', i.currency,
      'exchange_rate', i.exchange_rate::text, 'subtotal', (n.total - n.tax_total)::text,
      'tax_total', n.tax_total::text, 'total', n.total::text, 'original_number', i.invoice_number)
    INTO v_customer, v_invoice, v_doc FROM public.sales_credit_notes n JOIN public.sales_invoices i ON i.id = n.invoice_id
    WHERE n.id = p_source_id AND n.company_id = p_company_id AND n.status = 'posted';
    v_note_tax := public.myinvois_invoice_tax_type(v_invoice);
    SELECT jsonb_agg(jsonb_build_object('description', l.description, 'quantity', '1',
      'unit_price', (l.amount - l.tax_amount)::text, 'net', (l.amount - l.tax_amount)::text, 'tax', l.tax_amount::text,
      'tax_rate', il.tax_rate::text, 'tax_type', COALESCE(t.myinvois_tax_type, CASE WHEN l.tax_amount > 0 THEN v_note_tax END),
      'classification', COALESCE(NULLIF(il.classification_code, ''), v_settings.default_classification_code)) ORDER BY l.id)
    INTO v_lines FROM public.sales_credit_note_lines l
    LEFT JOIN public.sales_invoice_lines il ON il.id = l.invoice_line_id
    LEFT JOIN public.tax_codes t ON t.id = il.tax_code_id
    WHERE l.credit_note_id = p_source_id;
  ELSIF p_source_type = 'sales_debit_note' THEN
    SELECT n.customer_id, n.invoice_id, jsonb_build_object('number', n.debit_note_number, 'currency', n.currency,
      'exchange_rate', n.exchange_rate::text, 'subtotal', (n.total - n.tax_total)::text,
      'tax_total', n.tax_total::text, 'total', n.total::text, 'original_number', i.invoice_number)
    INTO v_customer, v_invoice, v_doc FROM public.sales_debit_notes n LEFT JOIN public.sales_invoices i ON i.id = n.invoice_id
    WHERE n.id = p_source_id AND n.company_id = p_company_id AND n.status = 'posted';
    v_note_tax := public.myinvois_invoice_tax_type(v_invoice);
    SELECT jsonb_agg(jsonb_build_object('description', l.description, 'quantity', '1',
      'unit_price', (l.amount - l.tax_amount)::text, 'net', (l.amount - l.tax_amount)::text, 'tax', l.tax_amount::text,
      'tax_type', CASE WHEN l.tax_amount > 0 THEN v_note_tax END,
      'classification', v_settings.default_classification_code) ORDER BY l.id)
    INTO v_lines FROM public.sales_debit_note_lines l WHERE l.debit_note_id = p_source_id;
  ELSE
    RAISE EXCEPTION 'unsupported MyInvois source type';
  END IF;
  IF v_doc IS NULL THEN RAISE EXCEPTION 'posted MyInvois source document not found'; END IF;

  IF v_invoice IS NOT NULL THEN
    v_doc := v_doc || jsonb_build_object('original_uuid', (
      SELECT s.lhdn_uuid FROM public.ar_myinvois_submissions s
      WHERE s.company_id = p_company_id AND s.source_type = 'sales_invoice' AND s.source_id = v_invoice
        AND s.environment = p_environment AND s.status = 'valid'));
  END IF;

  RETURN v_doc || jsonb_build_object(
    'source_type', p_source_type,
    'lines', COALESCE(v_lines, '[]'::jsonb),
    'supplier', (SELECT jsonb_build_object('name', c.legal_name, 'tin', c.tin, 'registration_no', c.registration_no,
      'scheme', 'BRN', 'sst_no', v_settings.supplier_sst_no, 'email', v_settings.supplier_email,
      'phone', v_settings.supplier_phone, 'address', v_settings.supplier_address_line1, 'city', v_settings.supplier_city,
      'state', v_settings.supplier_state, 'postcode', v_settings.supplier_postcode, 'country', v_settings.supplier_country,
      'msic', v_settings.supplier_msic, 'activity', v_settings.supplier_activity)
      FROM public.companies c WHERE c.id = p_company_id),
    'buyer', (SELECT jsonb_build_object('name', c.name, 'tin', c.tin, 'registration_no', c.registration_no,
      'scheme', CASE WHEN c.customer_type = 'business' THEN 'BRN' WHEN c.residency = 'foreign' THEN 'PASSPORT' ELSE 'NRIC' END,
      'sst_no', c.sst_registration_no, 'email', c.email, 'phone', c.phone,
      'address', a.line1, 'address2', a.line2, 'city', a.city, 'state', a.state, 'postcode', a.postcode,
      'country', CASE WHEN a.country = 'MY' THEN 'MYS' ELSE a.country END)
      FROM public.customers c LEFT JOIN public.customer_addresses a ON a.customer_id = c.id AND a.address_type = 'billing'
      WHERE c.id = v_customer)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.preview_myinvois_document(p_company_id uuid, p_source_type text, p_source_id uuid, p_environment text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  PERFORM public.require_permission(p_company_id, 'ar.myinvois.submit');
  RETURN public.myinvois_source_document(p_company_id, p_source_type, p_source_id, p_environment);
END;
$$;

CREATE OR REPLACE FUNCTION public.myinvois_credential_status(p_company_id uuid, p_environment text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  PERFORM public.require_permission(p_company_id, 'einvoice.read');
  RETURN COALESCE((
    SELECT jsonb_build_object('configured', true, 'has_certificate', c.certificate_ciphertext IS NOT NULL,
      'certificate_expires_at', c.certificate_expires_at, 'certificate_subject', c.certificate_subject, 'updated_at', c.updated_at)
    FROM public.integration_credentials c
    WHERE c.company_id = p_company_id AND c.provider = 'myinvois' AND c.environment = p_environment
  ), jsonb_build_object('configured', false));
END;
$$;

-- Worker and server-only functions.

CREATE OR REPLACE FUNCTION public.store_myinvois_credentials(
  p_company_id uuid, p_environment text, p_actor uuid, p_client_id text, p_client_secret text,
  p_certificate text, p_private_key text, p_expires_at timestamptz, p_subject text
) RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.memberships m JOIN public.role_permissions rp ON rp.role_code = m.role_code
    WHERE m.company_id = p_company_id AND m.user_id = p_actor AND m.status = 'active' AND rp.permission_code = 'settings.manage'
  ) THEN RAISE EXCEPTION 'permission denied: settings.manage'; END IF;
  INSERT INTO public.integration_credentials (company_id, environment, client_id_ciphertext, client_secret_ciphertext,
    certificate_ciphertext, private_key_ciphertext, certificate_expires_at, certificate_subject, updated_by)
  VALUES (p_company_id, p_environment, p_client_id, p_client_secret, p_certificate, p_private_key, p_expires_at, p_subject, p_actor)
  ON CONFLICT (company_id, provider, environment) DO UPDATE SET
    client_id_ciphertext = EXCLUDED.client_id_ciphertext, client_secret_ciphertext = EXCLUDED.client_secret_ciphertext,
    certificate_ciphertext = EXCLUDED.certificate_ciphertext, private_key_ciphertext = EXCLUDED.private_key_ciphertext,
    certificate_expires_at = EXCLUDED.certificate_expires_at, certificate_subject = EXCLUDED.certificate_subject,
    updated_by = EXCLUDED.updated_by, updated_at = now();
  PERFORM public.myinvois_audit(p_company_id, p_actor, 'myinvois.credentials_updated', 'company', p_company_id, NULL,
    jsonb_build_object('environment', p_environment, 'certificate_expires_at', p_expires_at));
END;
$$;

CREATE OR REPLACE FUNCTION public.load_myinvois_credentials(p_company_id uuid, p_environment text)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT jsonb_build_object('client_id', client_id_ciphertext, 'client_secret', client_secret_ciphertext,
    'certificate', certificate_ciphertext, 'private_key', private_key_ciphertext)
  FROM public.integration_credentials
  WHERE company_id = p_company_id AND provider = 'myinvois' AND environment = p_environment;
$$;

CREATE OR REPLACE FUNCTION public.claim_myinvois_jobs(p_environment text, p_limit integer DEFAULT 10, p_company_id uuid DEFAULT NULL)
RETURNS SETOF public.ar_myinvois_submissions
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  UPDATE public.ar_myinvois_submissions s
  SET lease_token = gen_random_uuid(), lease_expires_at = now() + interval '5 minutes'
  WHERE s.id IN (
    SELECT d.id FROM public.ar_myinvois_submissions d
    WHERE d.environment = p_environment AND d.pending_action IS NOT NULL AND d.next_attempt_at <= now()
      AND (d.lease_expires_at IS NULL OR d.lease_expires_at < now())
      AND (p_company_id IS NULL OR d.company_id = p_company_id)
    ORDER BY d.next_attempt_at
    LIMIT LEAST(GREATEST(p_limit, 1), 50)
    FOR UPDATE SKIP LOCKED
  )
  RETURNING s.*;
$$;

CREATE OR REPLACE FUNCTION public.myinvois_job_payload(p_submission_id uuid, p_lease uuid)
RETURNS text
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.ar_myinvois_submissions WHERE id = p_submission_id AND lease_token = p_lease) THEN
    RAISE EXCEPTION 'MyInvois job lease expired';
  END IF;
  RETURN (SELECT document_xml FROM public.myinvois_payloads WHERE submission_id = p_submission_id);
END;
$$;

-- Stores the signed payload once and marks the dispatch before the request leaves.
CREATE OR REPLACE FUNCTION public.begin_myinvois_dispatch(
  p_submission_id uuid, p_lease uuid, p_code_number text, p_xml text, p_hash text, p_issued_at timestamptz
) RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_row public.ar_myinvois_submissions%ROWTYPE;
BEGIN
  SELECT * INTO v_row FROM public.ar_myinvois_submissions WHERE id = p_submission_id AND lease_token = p_lease FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'MyInvois job lease expired'; END IF;
  IF v_row.pending_action IS DISTINCT FROM 'submit' OR v_row.status <> 'queued' THEN
    RAISE EXCEPTION 'MyInvois job is not awaiting submission';
  END IF;
  IF p_xml IS NOT NULL THEN
    IF EXISTS (SELECT 1 FROM public.myinvois_payloads WHERE submission_id = p_submission_id) THEN
      RAISE EXCEPTION 'MyInvois payload already exists';
    END IF;
    INSERT INTO public.myinvois_payloads (submission_id, company_id, document_xml, document_hash)
    VALUES (p_submission_id, v_row.company_id, p_xml, p_hash);
    UPDATE public.ar_myinvois_submissions SET code_number = p_code_number, document_hash = p_hash, issued_at = p_issued_at
    WHERE id = p_submission_id;
  END IF;
  UPDATE public.ar_myinvois_submissions SET dispatched_at = COALESCE(dispatched_at, now()), updated_at = now()
  WHERE id = p_submission_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.discard_myinvois_payload(p_submission_id uuid, p_lease uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  UPDATE public.ar_myinvois_submissions SET dispatched_at = NULL, document_hash = NULL, issued_at = NULL
  WHERE id = p_submission_id AND lease_token = p_lease AND status = 'queued';
  IF NOT FOUND THEN RAISE EXCEPTION 'MyInvois job lease expired'; END IF;
  DELETE FROM public.myinvois_payloads WHERE submission_id = p_submission_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.finish_myinvois_job(p_submission_id uuid, p_lease uuid, p_result jsonb)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_old public.ar_myinvois_submissions%ROWTYPE;
  v_new public.ar_myinvois_submissions%ROWTYPE;
  v_status text;
  v_next text := NULLIF(p_result->>'next_action', '');
  v_error text := left(NULLIF(p_result->>'error', ''), 2000);
BEGIN
  SELECT * INTO v_old FROM public.ar_myinvois_submissions WHERE id = p_submission_id AND lease_token = p_lease FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'MyInvois job lease expired'; END IF;
  v_status := COALESCE(NULLIF(p_result->>'status', ''), v_old.status);

  IF NOT (
    v_status = v_old.status
    OR (v_old.status = 'queued' AND v_status IN ('submitted', 'valid', 'invalid', 'cancelled', 'failed'))
    OR (v_old.status = 'submitted' AND v_status IN ('valid', 'invalid', 'cancelled'))
    OR (v_old.status = 'valid' AND v_status = 'cancelled')
  ) THEN
    RAISE EXCEPTION 'invalid MyInvois status change from % to %', v_old.status, v_status;
  END IF;
  IF v_status = 'valid' AND (COALESCE(NULLIF(p_result->>'uuid', ''), v_old.lhdn_uuid) IS NULL
      OR COALESCE(NULLIF(p_result->>'long_id', ''), v_old.long_id) IS NULL) THEN
    RAISE EXCEPTION 'MyInvois cannot be marked valid before LHDN confirmation';
  END IF;
  IF v_status = 'submitted' AND COALESCE(NULLIF(p_result->>'submission_uid', ''), v_old.submission_uid) IS NULL THEN
    RAISE EXCEPTION 'MyInvois submission UID is required';
  END IF;
  IF v_status = 'queued' AND v_next IS DISTINCT FROM 'submit' THEN
    RAISE EXCEPTION 'a queued MyInvois document must stay scheduled';
  END IF;

  IF COALESCE((p_result->>'clear_dispatch')::boolean, false) AND v_old.status = 'queued' THEN
    DELETE FROM public.myinvois_payloads WHERE submission_id = p_submission_id;
  END IF;

  UPDATE public.ar_myinvois_submissions SET
    status = v_status,
    pending_action = v_next,
    next_attempt_at = CASE WHEN v_next IS NULL THEN NULL
      ELSE now() + make_interval(secs => GREATEST(COALESCE((p_result->>'delay_seconds')::integer, 0), 0)) END,
    retry_count = CASE WHEN COALESCE((p_result->>'retry')::boolean, false) THEN retry_count + 1 ELSE 0 END,
    lease_token = NULL, lease_expires_at = NULL,
    submission_uid = COALESCE(NULLIF(p_result->>'submission_uid', ''), submission_uid),
    lhdn_uuid = COALESCE(NULLIF(p_result->>'uuid', ''), lhdn_uuid),
    long_id = COALESCE(NULLIF(p_result->>'long_id', ''), long_id),
    validation_url = CASE WHEN v_status = 'valid'
      THEN COALESCE(NULLIF(p_result->>'uuid', ''), lhdn_uuid) || '/share/' || COALESCE(NULLIF(p_result->>'long_id', ''), long_id)
      ELSE validation_url END,
    validated_at = COALESCE(validated_at, NULLIF(p_result->>'validated_at', '')::timestamptz),
    cancelled_at = COALESCE(NULLIF(p_result->>'cancelled_at', '')::timestamptz, cancelled_at),
    reject_requested_at = COALESCE(NULLIF(p_result->>'reject_requested_at', '')::timestamptz, reject_requested_at),
    status_reason = COALESCE(left(NULLIF(p_result->>'status_reason', ''), 500), status_reason),
    dispatched_at = CASE WHEN COALESCE((p_result->>'clear_dispatch')::boolean, false) AND v_old.status = 'queued' THEN NULL ELSE dispatched_at END,
    document_hash = CASE WHEN COALESCE((p_result->>'clear_dispatch')::boolean, false) AND v_old.status = 'queued' THEN NULL ELSE document_hash END,
    issued_at = CASE WHEN COALESCE((p_result->>'clear_dispatch')::boolean, false) AND v_old.status = 'queued' THEN NULL ELSE issued_at END,
    action_reason = CASE WHEN v_next = 'cancel' THEN action_reason END,
    attempt_count = attempt_count + 1,
    last_error = v_error,
    updated_at = now()
  WHERE id = p_submission_id RETURNING * INTO v_new;

  INSERT INTO public.ar_myinvois_attempts (company_id, submission_id, attempt_number, operation, request_payload,
    response_payload, response_status, error_message)
  VALUES (v_old.company_id, v_old.id, v_new.attempt_count, v_old.pending_action,
    jsonb_build_object('code_number', v_new.code_number, 'document_hash', v_new.document_hash),
    p_result->'response', NULLIF(p_result->>'http_status', '')::integer, v_error);

  PERFORM public.myinvois_sync_source(v_new);
  IF v_new.status <> v_old.status OR (v_old.pending_action = 'cancel' AND v_new.pending_action IS DISTINCT FROM 'cancel') THEN
    PERFORM public.myinvois_audit(v_old.company_id, v_old.requested_by, 'myinvois.' || v_new.status,
      'ar_myinvois_submission', v_old.id, jsonb_build_object('status', v_old.status),
      jsonb_build_object('status', v_new.status, 'uuid', v_new.lhdn_uuid, 'submission_uid', v_new.submission_uid,
        'reason', COALESCE(v_old.action_reason, v_new.status_reason), 'error', v_error));
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.claim_myinvois_rejections(p_environment text, p_limit integer DEFAULT 5, p_company_id uuid DEFAULT NULL)
RETURNS SETOF public.myinvois_rejections
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  UPDATE public.myinvois_rejections r
  SET lease_token = gen_random_uuid(), lease_expires_at = now() + interval '5 minutes'
  WHERE r.id IN (
    SELECT d.id FROM public.myinvois_rejections d
    WHERE d.environment = p_environment AND d.status = 'pending' AND d.next_attempt_at <= now()
      AND (d.lease_expires_at IS NULL OR d.lease_expires_at < now())
      AND (p_company_id IS NULL OR d.company_id = p_company_id)
    ORDER BY d.next_attempt_at LIMIT LEAST(GREATEST(p_limit, 1), 20)
    FOR UPDATE SKIP LOCKED
  )
  RETURNING r.*;
$$;

CREATE OR REPLACE FUNCTION public.finish_myinvois_rejection(p_id uuid, p_lease uuid, p_result jsonb)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_row public.myinvois_rejections%ROWTYPE;
  v_status text := COALESCE(p_result->>'status', 'failed');
BEGIN
  UPDATE public.myinvois_rejections SET
    status = v_status,
    internal_id = COALESCE(NULLIF(p_result->>'internal_id', ''), internal_id),
    issuer_name = COALESCE(NULLIF(p_result->>'issuer_name', ''), issuer_name),
    last_error = left(NULLIF(p_result->>'error', ''), 2000),
    retry_count = CASE WHEN v_status = 'pending' THEN retry_count + 1 ELSE retry_count END,
    next_attempt_at = CASE WHEN v_status = 'pending'
      THEN now() + make_interval(secs => GREATEST(COALESCE((p_result->>'delay_seconds')::integer, 60), 0)) END,
    lease_token = NULL, lease_expires_at = NULL, updated_at = now()
  WHERE id = p_id AND lease_token = p_lease RETURNING * INTO v_row;
  IF NOT FOUND THEN RAISE EXCEPTION 'MyInvois job lease expired'; END IF;
  IF v_status <> 'pending' THEN
    PERFORM public.myinvois_audit(v_row.company_id, v_row.requested_by, CASE WHEN v_status = 'requested' THEN 'myinvois.rejection_accepted' ELSE 'myinvois.rejection_failed' END,
      'myinvois_rejection', v_row.id, NULL,
      jsonb_build_object('uuid', v_row.lhdn_uuid, 'reason', v_row.reason, 'error', v_row.last_error));
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.myinvois_company_identity(p_company_id uuid)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT jsonb_build_object('tin', tin, 'registration_no', registration_no) FROM public.companies WHERE id = p_company_id;
$$;

CREATE OR REPLACE FUNCTION public.record_myinvois_exchange(p_company_id uuid, p_environment text, p_exchange jsonb)
RETURNS void
LANGUAGE sql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  INSERT INTO public.myinvois_exchanges (company_id, environment, operation, request_method, request_url,
    request_headers, request_body, response_status, response_headers, response_body)
  VALUES (p_company_id, p_environment, p_exchange->>'operation', p_exchange->>'requestMethod', p_exchange->>'requestUrl',
    COALESCE(p_exchange->'requestHeaders', '{}'::jsonb), p_exchange->'requestBody',
    NULLIF(p_exchange->>'responseStatus', '')::integer, p_exchange->'responseHeaders', p_exchange->'responseBody');
$$;

DO $$
DECLARE
  f regprocedure;
BEGIN
  FOR f IN SELECT p.oid::regprocedure FROM pg_proc p
    WHERE p.pronamespace = 'public'::regnamespace AND p.proname IN (
      'myinvois_audit', 'myinvois_sync_source', 'myinvois_invoice_tax_type', 'set_myinvois_tax_type', 'myinvois_source_document', 'queue_myinvois_submission',
      'request_myinvois_action', 'request_myinvois_rejection', 'preview_myinvois_document', 'myinvois_credential_status',
      'store_myinvois_credentials', 'load_myinvois_credentials', 'claim_myinvois_jobs', 'myinvois_job_payload',
      'begin_myinvois_dispatch', 'discard_myinvois_payload', 'finish_myinvois_job', 'claim_myinvois_rejections',
      'finish_myinvois_rejection', 'myinvois_company_identity', 'record_myinvois_exchange')
  LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', f);
  END LOOP;
END;
$$;

GRANT EXECUTE ON FUNCTION public.queue_myinvois_submission(uuid, text, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.request_myinvois_action(uuid, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.request_myinvois_rejection(uuid, text, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.preview_myinvois_document(uuid, text, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.myinvois_credential_status(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_myinvois_tax_type(uuid, text) TO authenticated;

GRANT EXECUTE ON FUNCTION public.myinvois_source_document(uuid, text, uuid, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.store_myinvois_credentials(uuid, text, uuid, text, text, text, text, timestamptz, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.load_myinvois_credentials(uuid, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.claim_myinvois_jobs(text, integer, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.myinvois_job_payload(uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.begin_myinvois_dispatch(uuid, uuid, text, text, text, timestamptz) TO service_role;
GRANT EXECUTE ON FUNCTION public.discard_myinvois_payload(uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.finish_myinvois_job(uuid, uuid, jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.claim_myinvois_rejections(text, integer, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.finish_myinvois_rejection(uuid, uuid, jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.myinvois_company_identity(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.record_myinvois_exchange(uuid, text, jsonb) TO service_role;

INSERT INTO public.schema_migrations (version)
VALUES ('202612280030_myinvois_processing')
ON CONFLICT (version) DO NOTHING;
