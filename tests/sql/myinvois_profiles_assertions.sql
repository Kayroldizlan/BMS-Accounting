-- MyInvois profile assertions for migration 029. Uses the disposable Corrections A company.

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'd5000000-0000-0000-0000-000000000001', false);

DO $$
DECLARE
  v_company uuid := (SELECT id FROM public.companies WHERE legal_name = 'Corrections A');
  v_customer uuid := (SELECT id FROM public.customers WHERE company_id = v_company AND customer_code = 'FX1');
  v_receivable uuid := (SELECT receivable_account_id FROM public.ar_settings WHERE company_id = v_company);
BEGIN
  PERFORM public.update_myinvois_company_profile(v_company,
    '{"tin":"C123","registration_no":"2020","msic":"47111","activity":"Retail","phone":"0123","address":"1 Road","city":"KL","state":"14","postcode":"50000","classification":"022"}');
  IF (SELECT tin FROM public.companies WHERE id = v_company) <> 'C123'
     OR (SELECT supplier_msic FROM public.ar_settings WHERE company_id = v_company) <> '47111'
     OR (SELECT default_classification_code FROM public.ar_settings WHERE company_id = v_company) <> '022'
     OR (SELECT receivable_account_id FROM public.ar_settings WHERE company_id = v_company) <> v_receivable THEN
    RAISE EXCEPTION 'company profile was not saved correctly';
  END IF;

  BEGIN
    PERFORM public.update_myinvois_company_profile(v_company, '{"msic":"12"}');
    RAISE EXCEPTION 'invalid MSIC was accepted';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM NOT LIKE '%MSIC code%' THEN RAISE; END IF;
  END;

  PERFORM public.update_myinvois_customer_profile(v_customer,
    '{"tin":"C999","registration_no":"1999","phone":"0199","address":"2 Road","city":"Ipoh","state":"08","postcode":"30000"}');
  IF (SELECT registration_no FROM public.customers WHERE id = v_customer) <> '1999'
     OR (SELECT city FROM public.customer_addresses WHERE customer_id = v_customer AND address_type = 'billing') <> 'Ipoh' THEN
    RAISE EXCEPTION 'customer profile was not saved correctly';
  END IF;
  IF (SELECT count(*) FROM public.audit_events WHERE company_id = v_company AND action LIKE 'myinvois.%_profile_updated') <> 2 THEN
    RAISE EXCEPTION 'profile updates were not audited';
  END IF;

  PERFORM set_config('request.jwt.claim.sub', 'd5000000-0000-0000-0000-000000000003', false);
  BEGIN
    PERFORM public.update_myinvois_company_profile(v_company, '{}');
    RAISE EXCEPTION 'auditor updated the company profile';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM NOT LIKE 'permission denied%' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM public.update_myinvois_customer_profile(v_customer, '{}');
    RAISE EXCEPTION 'auditor updated the customer profile';
  EXCEPTION WHEN raise_exception THEN
    IF SQLERRM NOT LIKE 'permission denied%' THEN RAISE; END IF;
  END;
END;
$$;

RESET ROLE;
