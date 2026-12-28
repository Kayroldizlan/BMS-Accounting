-- Audited updates for the company and customer identity MyInvois needs.
-- No existing rows are modified by this migration.

ALTER TABLE public.ar_settings
  ADD COLUMN default_classification_code text CHECK (default_classification_code ~ '^[0-9]{3}$');

CREATE OR REPLACE FUNCTION public.update_myinvois_company_profile(p_company_id uuid, p_profile jsonb)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_company public.companies%ROWTYPE;
  v_settings public.ar_settings%ROWTYPE;
  v_msic text := NULLIF(trim(p_profile->>'msic'), '');
  v_state text := NULLIF(trim(p_profile->>'state'), '');
  v_class text := NULLIF(trim(p_profile->>'classification'), '');
BEGIN
  IF p_profile IS NULL OR jsonb_typeof(p_profile) <> 'object' THEN RAISE EXCEPTION 'profile must be an object'; END IF;
  PERFORM public.require_permission(p_company_id, 'settings.manage');
  SELECT * INTO v_company FROM public.companies WHERE id = p_company_id FOR UPDATE;
  SELECT * INTO v_settings FROM public.ar_settings WHERE company_id = p_company_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'receivable account mapping is missing'; END IF;
  IF v_msic IS NOT NULL AND v_msic !~ '^[0-9]{5}$' THEN RAISE EXCEPTION 'MSIC code must be five digits'; END IF;
  IF v_state IS NOT NULL AND v_state !~ '^(0[1-9]|1[0-7])$' THEN RAISE EXCEPTION 'state code must be 01 to 17'; END IF;
  IF v_class IS NOT NULL AND v_class !~ '^[0-9]{3}$' THEN RAISE EXCEPTION 'classification code must be three digits'; END IF;

  UPDATE public.companies
  SET tin = NULLIF(trim(p_profile->>'tin'), ''),
      registration_no = NULLIF(trim(p_profile->>'registration_no'), ''),
      updated_at = now()
  WHERE id = p_company_id;
  UPDATE public.ar_settings
  SET supplier_sst_no = NULLIF(trim(p_profile->>'sst_no'), ''),
      supplier_msic = v_msic,
      supplier_activity = NULLIF(trim(p_profile->>'activity'), ''),
      supplier_phone = NULLIF(trim(p_profile->>'phone'), ''),
      supplier_email = NULLIF(trim(p_profile->>'email'), ''),
      supplier_address_line1 = NULLIF(trim(p_profile->>'address'), ''),
      supplier_city = NULLIF(trim(p_profile->>'city'), ''),
      supplier_state = v_state,
      supplier_postcode = NULLIF(trim(p_profile->>'postcode'), ''),
      default_classification_code = v_class
  WHERE company_id = p_company_id;

  PERFORM public.write_audit(
    p_company_id, 'myinvois.company_profile_updated', 'company', p_company_id::text,
    jsonb_build_object('tin', v_company.tin, 'registration_no', v_company.registration_no,
      'sst_no', v_settings.supplier_sst_no, 'msic', v_settings.supplier_msic, 'activity', v_settings.supplier_activity,
      'phone', v_settings.supplier_phone, 'email', v_settings.supplier_email, 'address', v_settings.supplier_address_line1,
      'city', v_settings.supplier_city, 'state', v_settings.supplier_state, 'postcode', v_settings.supplier_postcode,
      'classification', v_settings.default_classification_code),
    p_profile
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.update_myinvois_customer_profile(p_customer_id uuid, p_profile jsonb)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_customer public.customers%ROWTYPE;
  v_address text := NULLIF(trim(p_profile->>'address'), '');
  v_state text := NULLIF(trim(p_profile->>'state'), '');
  v_existing public.customer_addresses%ROWTYPE;
BEGIN
  SELECT * INTO v_customer FROM public.customers WHERE id = p_customer_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'customer not found'; END IF;
  PERFORM public.require_permission(v_customer.company_id, 'ar.customer.update');
  IF p_profile IS NULL OR jsonb_typeof(p_profile) <> 'object' THEN RAISE EXCEPTION 'profile must be an object'; END IF;
  IF v_state IS NOT NULL AND v_state !~ '^(0[1-9]|1[0-7])$' THEN RAISE EXCEPTION 'state code must be 01 to 17'; END IF;

  UPDATE public.customers
  SET tin = NULLIF(trim(p_profile->>'tin'), ''),
      registration_no = NULLIF(trim(p_profile->>'registration_no'), ''),
      sst_registration_no = NULLIF(trim(p_profile->>'sst_no'), ''),
      phone = NULLIF(trim(p_profile->>'phone'), ''),
      email = NULLIF(trim(p_profile->>'email'), ''),
      updated_by = auth.uid(),
      updated_at = now()
  WHERE id = p_customer_id;

  SELECT * INTO v_existing FROM public.customer_addresses
  WHERE customer_id = p_customer_id AND address_type = 'billing';
  IF v_address IS NOT NULL THEN
    PERFORM public.upsert_customer_address(
      p_customer_id, 'billing', v_address,
      NULLIF(trim(p_profile->>'city'), ''), v_state, NULLIF(trim(p_profile->>'postcode'), ''),
      COALESCE(v_existing.country, 'MY'), v_existing.line2
    );
  END IF;

  PERFORM public.write_audit(
    v_customer.company_id, 'myinvois.customer_profile_updated', 'customer', p_customer_id::text,
    jsonb_build_object('tin', v_customer.tin, 'registration_no', v_customer.registration_no,
      'sst_no', v_customer.sst_registration_no, 'phone', v_customer.phone, 'email', v_customer.email,
      'address', v_existing.line1, 'city', v_existing.city, 'state', v_existing.state, 'postcode', v_existing.postcode),
    p_profile
  );
END;
$$;

REVOKE ALL ON FUNCTION public.update_myinvois_company_profile(uuid, jsonb) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.update_myinvois_customer_profile(uuid, jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.update_myinvois_company_profile(uuid, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_myinvois_customer_profile(uuid, jsonb) TO authenticated;

INSERT INTO public.schema_migrations (version)
VALUES ('202612280029_myinvois_profiles')
ON CONFLICT (version) DO NOTHING;
