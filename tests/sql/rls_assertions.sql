-- Isolation, permission, immutability, and validation-status assertions.
-- These users exist only inside the disposable test database.

INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
  ('11111111-1111-1111-1111-111111111111', 'owner-a@example.test', '{"full_name":"Owner A"}'),
  ('22222222-2222-2222-2222-222222222222', 'owner-b@example.test', '{"full_name":"Owner B"}'),
  ('33333333-3333-3333-3333-333333333333', 'viewer-a@example.test', '{"full_name":"Viewer A"}');

GRANT authenticated TO postgres;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', false);
SELECT public.create_company('Company A', '202001000001', 'C11111111111', 'HQ A');

SELECT set_config('request.jwt.claim.sub', '22222222-2222-2222-2222-222222222222', false);
SELECT public.create_company('Company B', '202001000002', 'C22222222222', 'HQ B');

RESET ROLE;

INSERT INTO public.memberships (company_id, user_id, role_code, status)
SELECT c.id, '33333333-3333-3333-3333-333333333333', 'viewer', 'active'
FROM public.companies c
WHERE c.legal_name = 'Company A';

GRANT SELECT ON public.companies TO authenticated;
GRANT SELECT ON public.branches TO authenticated;
GRANT SELECT ON public.audit_events TO authenticated;
GRANT SELECT ON public.memberships TO authenticated;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '11111111-1111-1111-1111-111111111111', false);

DO $$
DECLARE
  visible integer;
BEGIN
  SELECT count(*) INTO visible FROM public.companies;
  IF visible <> 1 THEN
    RAISE EXCEPTION 'owner A should see only company A, saw %', visible;
  END IF;

  SELECT count(*) INTO visible FROM public.companies WHERE legal_name = 'Company B';
  IF visible <> 0 THEN
    RAISE EXCEPTION 'owner A could read company B';
  END IF;
END;
$$;

SELECT set_config('request.jwt.claim.sub', '33333333-3333-3333-3333-333333333333', false);

DO $$
DECLARE
  visible integer;
BEGIN
  SELECT count(*) INTO visible FROM public.audit_events;
  IF visible <> 0 THEN
    RAISE EXCEPTION 'viewer should not read audit events, saw %', visible;
  END IF;
END;
$$;

RESET ROLE;

DO $$
BEGIN
  BEGIN
    UPDATE public.audit_events SET action = 'tampered';
    RAISE EXCEPTION 'audit update should have failed';
  EXCEPTION
    WHEN others THEN
      IF SQLERRM = 'audit update should have failed' THEN
        RAISE;
      END IF;
  END;
END;
$$;

DO $$
DECLARE
  company uuid;
BEGIN
  SELECT id INTO company FROM public.companies WHERE legal_name = 'Company A';
  BEGIN
    INSERT INTO public.myinvois_documents (
      company_id, environment, internal_reference, lhdn_status
    ) VALUES (
      company, 'sandbox', 'INV-TEST-1', 'valid'
    );
    RAISE EXCEPTION 'valid status without LHDN confirmation should have failed';
  EXCEPTION
    WHEN others THEN
      IF SQLERRM = 'valid status without LHDN confirmation should have failed' THEN
        RAISE;
      END IF;
  END;
END;
$$;

DO $$
DECLARE
  numeric_columns integer;
BEGIN
  SELECT count(*) INTO numeric_columns
  FROM information_schema.columns
  WHERE table_schema = 'public'
    AND data_type IN ('real', 'double precision');
  IF numeric_columns <> 0 THEN
    RAISE EXCEPTION 'floating point columns are not allowed';
  END IF;
END;
$$;
