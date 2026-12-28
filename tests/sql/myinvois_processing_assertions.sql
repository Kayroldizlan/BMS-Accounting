-- MyInvois queue processing assertions for migration 030. Disposable database only.

CREATE TEMP TABLE mq (key text PRIMARY KEY, id uuid NOT NULL);
CREATE FUNCTION pg_temp.mq(p_key text) RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT id FROM mq WHERE key = p_key $$;
CREATE FUNCTION pg_temp.mq_err(p_sql text, p_fragment text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  BEGIN
    EXECUTE p_sql;
  EXCEPTION WHEN others THEN
    IF position(p_fragment IN SQLERRM) = 0 THEN
      RAISE EXCEPTION 'expected error containing "%" from %, got "%"', p_fragment, p_sql, SQLERRM;
    END IF;
    RETURN;
  END;
  RAISE EXCEPTION 'expected error containing "%" from %', p_fragment, p_sql;
END;
$$;
CREATE FUNCTION pg_temp.mq_ok(p_condition boolean, p_label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF p_condition IS NOT TRUE THEN RAISE EXCEPTION 'assertion failed: %', p_label; END IF;
END;
$$;
CREATE FUNCTION pg_temp.mq_as(p_user integer) RETURNS void LANGUAGE sql AS $$
  SELECT set_config('request.jwt.claim.sub', 'd5000000-0000-0000-0000-00000000000' || p_user, false) $$;
CREATE FUNCTION pg_temp.mq_claim() RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE
  v_job public.ar_myinvois_submissions%ROWTYPE;
BEGIN
  SELECT * INTO v_job FROM public.claim_myinvois_jobs('sandbox', 10, pg_temp.mq('company')) WHERE id = pg_temp.mq('sub');
  IF v_job.id IS NULL THEN RAISE EXCEPTION 'expected a claimable MyInvois job'; END IF;
  INSERT INTO mq VALUES ('lease', v_job.lease_token) ON CONFLICT (key) DO UPDATE SET id = EXCLUDED.id;
  RETURN v_job.lease_token;
END;
$$;
CREATE FUNCTION pg_temp.mq_finish(p_result jsonb) RETURNS void LANGUAGE sql AS $$
  SELECT public.finish_myinvois_job(pg_temp.mq('sub'), pg_temp.mq('lease'), p_result) $$;

GRANT ALL ON mq TO authenticated, service_role;
DO $$
DECLARE f regprocedure;
BEGIN
  FOR f IN SELECT oid::regprocedure FROM pg_proc WHERE pronamespace = pg_my_temp_schema() LOOP
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated, service_role', f);
  END LOOP;
END;
$$;

INSERT INTO mq SELECT 'company', id FROM public.companies WHERE legal_name = 'Corrections A';
INSERT INTO mq SELECT 'customer', id FROM public.customers WHERE company_id = pg_temp.mq('company') AND customer_code = 'FX1';
INSERT INTO mq SELECT 'legacy', id FROM public.ar_myinvois_submissions WHERE company_id = pg_temp.mq('company') AND source_type = 'sales_credit_note';
WITH t AS (INSERT INTO public.tax_codes (company_id, code, name, rate) VALUES (pg_temp.mq('company'), 'MQ8', 'Service', 0.08) RETURNING id)
INSERT INTO mq SELECT 'tax', id FROM t;

-- Legacy queued rows are left untouched until someone retries them.
SELECT pg_temp.mq_ok((SELECT pending_action IS NULL AND status = 'queued' FROM public.ar_myinvois_submissions WHERE id = pg_temp.mq('legacy')), 'legacy row untouched');

SET ROLE authenticated;
SELECT pg_temp.mq_as(1);
INSERT INTO mq VALUES ('invoice', public.create_sales_invoice(pg_temp.mq('company'), pg_temp.mq('customer'), '2026-08-01', '2026-08-31',
  'MYR', 1, 'exclusive', 0, jsonb_build_array(jsonb_build_object('description', 'Work', 'quantity', '2', 'unit_price', '50', 'tax_code_id', pg_temp.mq('tax')))));
SELECT pg_temp.mq_err(format('SELECT public.queue_myinvois_submission(%L, %L, %L, %L)', pg_temp.mq('company'), 'sales_invoice', pg_temp.mq('invoice'), 'sandbox'), 'only a posted invoice');
SELECT public.post_sales_invoice(pg_temp.mq('invoice'));
INSERT INTO mq VALUES ('cn', public.create_credit_note(pg_temp.mq('invoice'), '2026-08-02', '[{"description":"Adj","quantity":"1","amount":"10.8","tax_amount":"0.8"}]'::jsonb));
SELECT public.post_credit_note(pg_temp.mq('cn'));
INSERT INTO mq VALUES ('dn', public.create_debit_note(pg_temp.mq('company'), pg_temp.mq('customer'), '2026-08-02',
  '[{"description":"Extra","amount":"10.8","tax_amount":"0.8"}]'::jsonb, pg_temp.mq('invoice')));
SELECT public.post_debit_note(pg_temp.mq('dn'));
SELECT pg_temp.mq_err(format('SELECT public.queue_myinvois_submission(%L, %L, %L, %L)', pg_temp.mq('company'), 'sales_credit_note', pg_temp.mq('cn'), 'sandbox'), 'original invoice must be valid');

SELECT pg_temp.mq_err(format('SELECT public.set_myinvois_tax_type(%L, %L)', pg_temp.mq('tax'), '06'), 'tax type 06');
SELECT public.set_myinvois_tax_type(pg_temp.mq('tax'), '02');
SELECT pg_temp.mq_ok((public.preview_myinvois_document(pg_temp.mq('company'), 'sales_invoice', pg_temp.mq('invoice'), 'sandbox') #>> '{lines,0,tax_type}') = '02', 'invoice tax type');
SELECT pg_temp.mq_ok((public.preview_myinvois_document(pg_temp.mq('company'), 'sales_invoice', pg_temp.mq('invoice'), 'sandbox') #>> '{lines,0,classification}') = '022', 'default classification');
SELECT pg_temp.mq_ok((public.preview_myinvois_document(pg_temp.mq('company'), 'sales_invoice', pg_temp.mq('invoice'), 'sandbox') #>> '{buyer,country}') = 'MYS', 'buyer country');

INSERT INTO mq VALUES ('sub', public.queue_myinvois_submission(pg_temp.mq('company'), 'sales_invoice', pg_temp.mq('invoice'), 'sandbox'));
SELECT pg_temp.mq_ok(public.queue_myinvois_submission(pg_temp.mq('company'), 'sales_invoice', pg_temp.mq('invoice'), 'sandbox') = pg_temp.mq('sub'), 'queue is idempotent');
SELECT pg_temp.mq_ok((SELECT count(*) FROM public.audit_events WHERE action = 'myinvois.queued' AND entity_id = pg_temp.mq('sub')::text) = 1, 'one queue audit');
SELECT pg_temp.mq_ok((SELECT myinvois_status FROM public.sales_invoices WHERE id = pg_temp.mq('invoice')) = 'queued', 'invoice status synced');

-- Clients cannot drive the worker or read secrets.
SELECT pg_temp.mq_err(format('SELECT public.record_myinvois_result(%L, %L, %L, %L)', pg_temp.mq('sub'), 'valid', 'X', 'Y'), 'permission denied');
SELECT pg_temp.mq_err('SELECT public.claim_myinvois_jobs(''sandbox'')', 'permission denied');
SELECT pg_temp.mq_err(format('SELECT public.load_myinvois_credentials(%L, %L)', pg_temp.mq('company'), 'sandbox'), 'permission denied');
SELECT pg_temp.mq_err('SELECT * FROM public.myinvois_payloads', 'permission denied');
SELECT pg_temp.mq_err('SELECT * FROM public.integration_credentials', 'permission denied');
SELECT pg_temp.mq_err(format('SELECT public.myinvois_source_document(%L, %L, %L, %L)', pg_temp.mq('company'), 'sales_invoice', pg_temp.mq('invoice'), 'sandbox'), 'permission denied');

SELECT pg_temp.mq_as(2);
SELECT pg_temp.mq_err(format('SELECT public.queue_myinvois_submission(%L, %L, %L, %L)', pg_temp.mq('company'), 'sales_invoice', pg_temp.mq('invoice'), 'sandbox'), 'permission denied');
SELECT pg_temp.mq_err(format('SELECT public.request_myinvois_action(%L, %L, %L)', pg_temp.mq('sub'), 'cancel', 'x'), 'permission denied');
SELECT pg_temp.mq_err(format('SELECT public.request_myinvois_rejection(%L, %L, %L, %L)', pg_temp.mq('company'), 'sandbox', 'RECEIVEDUUID01', 'x'), 'permission denied');
SELECT pg_temp.mq_err(format('SELECT public.set_myinvois_tax_type(%L, %L)', pg_temp.mq('tax'), '01'), 'permission denied');
SELECT pg_temp.mq_as(4);
SELECT pg_temp.mq_err(format('SELECT public.myinvois_credential_status(%L, %L)', pg_temp.mq('company'), 'sandbox'), 'permission denied');
SELECT pg_temp.mq_as(5);
SELECT pg_temp.mq_err(format('SELECT public.request_myinvois_action(%L, %L)', pg_temp.mq('sub'), 'refresh'), 'permission denied');
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '', false);

SET ROLE service_role;
SELECT pg_temp.mq_err(format('SELECT public.store_myinvois_credentials(%L, %L, %L, %L, %L, %L, %L, now(), %L)', pg_temp.mq('company'), 'sandbox',
  'd5000000-0000-0000-0000-000000000002', 'a', 'b', 'c', 'd', 'S'), 'permission denied');
SELECT public.store_myinvois_credentials(pg_temp.mq('company'), 'sandbox', 'd5000000-0000-0000-0000-000000000001',
  'cipher-id', 'cipher-secret', 'cipher-cert', 'cipher-key', now() + interval '1 year', 'Subject');
SELECT pg_temp.mq_ok((public.load_myinvois_credentials(pg_temp.mq('company'), 'sandbox') ->> 'private_key') = 'cipher-key', 'credentials stored');
SELECT public.record_myinvois_exchange(pg_temp.mq('company'), 'sandbox', '{"operation":"login","requestMethod":"POST","requestUrl":"x","responseStatus":200}');

SELECT pg_temp.mq_claim();
SELECT pg_temp.mq_ok((SELECT count(*) FROM public.claim_myinvois_jobs('sandbox', 10, pg_temp.mq('company'))) = 0, 'leased job is not claimed twice');
SELECT pg_temp.mq_err(format('SELECT public.finish_myinvois_job(%L, gen_random_uuid(), %L)', pg_temp.mq('sub'), '{}'), 'lease expired');
SELECT public.begin_myinvois_dispatch(pg_temp.mq('sub'), pg_temp.mq('lease'), 'INV-X', '<Invoice/>', 'hash1', now());
SELECT pg_temp.mq_err(format('SELECT public.begin_myinvois_dispatch(%L, %L, %L, %L, %L, now())', pg_temp.mq('sub'), pg_temp.mq('lease'), 'INV-X', '<Other/>', 'h2'), 'payload already exists');
SELECT pg_temp.mq_err(format('SELECT pg_temp.mq_finish(%L)', '{"status":"valid","uuid":"U"}'), 'before LHDN confirmation');
SELECT pg_temp.mq_err(format('SELECT pg_temp.mq_finish(%L)', '{"status":"submitted"}'), 'submission UID is required');
SELECT pg_temp.mq_finish('{"next_action":"submit","delay_seconds":0,"retry":true,"error":"timeout"}');
SELECT pg_temp.mq_claim();
SELECT pg_temp.mq_ok(public.myinvois_job_payload(pg_temp.mq('sub'), pg_temp.mq('lease')) = '<Invoice/>', 'payload reused on retry');
SELECT pg_temp.mq_finish('{"status":"failed","error":"timeout"}');
RESET ROLE;

SET ROLE authenticated;
SELECT pg_temp.mq_as(1);
SELECT pg_temp.mq_ok((public.myinvois_credential_status(pg_temp.mq('company'), 'sandbox') ->> 'has_certificate')::boolean
  AND public.myinvois_credential_status(pg_temp.mq('company'), 'sandbox')::text NOT LIKE '%cipher%', 'status hides secrets');
SELECT public.request_myinvois_action(pg_temp.mq('sub'), 'retry');
SELECT pg_temp.mq_ok((SELECT dispatched_at IS NOT NULL AND document_hash = 'hash1' FROM public.ar_myinvois_submissions WHERE id = pg_temp.mq('sub')), 'unconfirmed dispatch kept');
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '', false);

SET ROLE service_role;
SELECT pg_temp.mq_claim();
SELECT pg_temp.mq_finish('{"status":"submitted","next_action":"poll","delay_seconds":0,"submission_uid":"SUBUID000001","uuid":"DOCUUID000001","http_status":202}');
SELECT pg_temp.mq_claim();
SELECT pg_temp.mq_finish(jsonb_build_object('status', 'valid', 'long_id', 'LONGID', 'validated_at', now()));
RESET ROLE;
SELECT pg_temp.mq_ok((SELECT validation_url = 'DOCUUID000001/share/LONGID' AND pending_action IS NULL FROM public.ar_myinvois_submissions WHERE id = pg_temp.mq('sub')), 'valid recorded');
SELECT pg_temp.mq_ok((SELECT myinvois_status FROM public.sales_invoices WHERE id = pg_temp.mq('invoice')) = 'valid', 'valid synced');
SELECT pg_temp.mq_ok((SELECT count(*) FROM public.ar_myinvois_attempts WHERE submission_id = pg_temp.mq('sub')) = 4, 'attempts recorded');
SELECT pg_temp.mq_err(format('DELETE FROM public.ar_myinvois_attempts WHERE submission_id = %L', pg_temp.mq('sub')), '');

SET ROLE authenticated;
SELECT pg_temp.mq_as(1);
SELECT pg_temp.mq_err(format('SELECT public.queue_myinvois_submission(%L, %L, %L, %L)', pg_temp.mq('company'), 'sales_invoice', pg_temp.mq('invoice'), 'sandbox'), 'already submitted');
SELECT pg_temp.mq_ok((public.preview_myinvois_document(pg_temp.mq('company'), 'sales_credit_note', pg_temp.mq('cn'), 'sandbox') ->> 'original_uuid') = 'DOCUUID000001', 'credit note reference');
SELECT pg_temp.mq_ok((public.preview_myinvois_document(pg_temp.mq('company'), 'sales_debit_note', pg_temp.mq('dn'), 'sandbox') #>> '{lines,0,tax_type}') = '02', 'debit note tax type');
SELECT public.queue_myinvois_submission(pg_temp.mq('company'), 'sales_credit_note', pg_temp.mq('cn'), 'sandbox');
SELECT pg_temp.mq_err(format('SELECT public.queue_myinvois_submission(%L, %L, %L, %L)', pg_temp.mq('company'), 'sales_debit_note', pg_temp.mq('dn'), 'production'), 'original invoice must be valid');
SELECT pg_temp.mq_err(format('SELECT public.request_myinvois_action(%L, %L, %L)', pg_temp.mq('sub'), 'cancel', ' '), 'reason');
SELECT public.request_myinvois_action(pg_temp.mq('sub'), 'cancel', 'Wrong price');
SELECT pg_temp.mq_err(format('SELECT public.request_myinvois_action(%L, %L)', pg_temp.mq('sub'), 'refresh'), 'cancellation is already pending');
SELECT pg_temp.mq_err(format('SELECT public.request_myinvois_rejection(%L, %L, %L, %L)', pg_temp.mq('company'), 'sandbox', 'DOCUUID000001', 'x'), 'only a received');
INSERT INTO mq VALUES ('rej', public.request_myinvois_rejection(pg_temp.mq('company'), 'sandbox', 'receiveduuid01', 'Wrong amount'));
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '', false);

SET ROLE service_role;
SELECT pg_temp.mq_claim();
SELECT pg_temp.mq_finish(jsonb_build_object('status', 'cancelled', 'cancelled_at', now(), 'status_reason', 'Wrong price'));
SELECT public.finish_myinvois_rejection(id, lease_token, '{"status":"requested","issuer_name":"Supplier"}')
FROM public.claim_myinvois_rejections('sandbox', 5, pg_temp.mq('company'));
RESET ROLE;
SELECT pg_temp.mq_ok((SELECT status FROM public.myinvois_rejections WHERE id = pg_temp.mq('rej')) = 'requested', 'rejection recorded');
SELECT pg_temp.mq_ok((SELECT count(*) FROM public.audit_events WHERE company_id = pg_temp.mq('company')
  AND action IN ('myinvois.submitted', 'myinvois.valid', 'myinvois.cancelled', 'myinvois.cancel_requested', 'myinvois.rejection_requested', 'myinvois.rejection_accepted', 'myinvois.credentials_updated')) = 7, 'worker audit trail');
SELECT pg_temp.mq_ok(NOT EXISTS (SELECT 1 FROM public.audit_events WHERE company_id = pg_temp.mq('company') AND after_state::text LIKE '%cipher%'), 'audit has no secrets');

SET ROLE authenticated;
SELECT pg_temp.mq_as(1);
SELECT pg_temp.mq_err(format('SELECT public.request_myinvois_rejection(%L, %L, %L, %L)', pg_temp.mq('company'), 'sandbox', 'RECEIVEDUUID01', 'x'), 'already rejected');
SELECT public.request_myinvois_action(pg_temp.mq('sub'), 'retry');
SELECT pg_temp.mq_ok((SELECT lhdn_uuid IS NULL AND dispatched_at IS NULL AND pending_action = 'submit' FROM public.ar_myinvois_submissions WHERE id = pg_temp.mq('sub')), 'cancelled document resubmits fresh');
SELECT pg_temp.mq_as(4);
SELECT pg_temp.mq_ok((SELECT count(*) FROM public.myinvois_rejections) = 0, 'viewer cannot read rejections');
RESET ROLE;
SELECT set_config('request.jwt.claim.sub', '', false);
