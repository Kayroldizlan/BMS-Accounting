-- Phase 0 security: helper functions, immutability, company bootstrap, RLS.

CREATE OR REPLACE FUNCTION public.forbid_mutation()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  RAISE EXCEPTION '% is immutable', TG_TABLE_NAME;
END;
$$;

CREATE TRIGGER audit_events_immutable
  BEFORE UPDATE OR DELETE ON public.audit_events
  FOR EACH ROW
  EXECUTE FUNCTION public.forbid_mutation();

CREATE TRIGGER myinvois_exchanges_immutable
  BEFORE UPDATE OR DELETE ON public.myinvois_exchanges
  FOR EACH ROW
  EXECUTE FUNCTION public.forbid_mutation();

CREATE OR REPLACE FUNCTION public.touch_updated_at()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at = now();
  RETURN NEW;
END;
$$;

CREATE TRIGGER profiles_touch BEFORE UPDATE ON public.profiles
  FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();
CREATE TRIGGER companies_touch BEFORE UPDATE ON public.companies
  FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();
CREATE TRIGGER branches_touch BEFORE UPDATE ON public.branches
  FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();
CREATE TRIGGER memberships_touch BEFORE UPDATE ON public.memberships
  FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();
CREATE TRIGGER company_settings_touch BEFORE UPDATE ON public.company_settings
  FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();
CREATE TRIGGER myinvois_outbox_touch BEFORE UPDATE ON public.myinvois_outbox
  FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();
CREATE TRIGGER myinvois_documents_touch BEFORE UPDATE ON public.myinvois_documents
  FOR EACH ROW EXECUTE FUNCTION public.touch_updated_at();

CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO public.profiles (id, full_name)
  VALUES (NEW.id, COALESCE(NEW.raw_user_meta_data ->> 'full_name', ''))
  ON CONFLICT (id) DO NOTHING;
  RETURN NEW;
END;
$$;

DO $$
BEGIN
  IF EXISTS (
    SELECT 1
    FROM information_schema.tables
    WHERE table_schema = 'auth' AND table_name = 'users'
  ) THEN
    DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
    CREATE TRIGGER on_auth_user_created
      AFTER INSERT ON auth.users
      FOR EACH ROW
      EXECUTE FUNCTION public.handle_new_user();
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.is_active_member(p_company_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.memberships
    WHERE company_id = p_company_id
      AND user_id = auth.uid()
      AND status = 'active'
  );
$$;

CREATE OR REPLACE FUNCTION public.has_permission(p_company_id uuid, p_permission text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.memberships m
    JOIN public.role_permissions rp ON rp.role_code = m.role_code
    WHERE m.company_id = p_company_id
      AND m.user_id = auth.uid()
      AND m.status = 'active'
      AND rp.permission_code = p_permission
  );
$$;

CREATE OR REPLACE FUNCTION public.write_audit(
  p_company_id uuid,
  p_action text,
  p_entity_type text,
  p_entity_id text,
  p_before jsonb,
  p_after jsonb
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'authentication required';
  END IF;
  IF p_company_id IS NOT NULL AND NOT public.is_active_member(p_company_id) THEN
    RAISE EXCEPTION 'not a member of this company';
  END IF;

  INSERT INTO public.audit_events (
    company_id, actor_user_id, action, entity_type, entity_id, before_state, after_state
  ) VALUES (
    p_company_id, auth.uid(), p_action, p_entity_type, p_entity_id, p_before, p_after
  )
  RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_company(
  p_legal_name text,
  p_registration_no text DEFAULT NULL,
  p_tin text DEFAULT NULL,
  p_branch_name text DEFAULT 'Head office'
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_user uuid := auth.uid();
  v_company uuid;
BEGIN
  IF v_user IS NULL THEN
    RAISE EXCEPTION 'authentication required';
  END IF;

  INSERT INTO public.profiles (id, full_name)
  VALUES (v_user, '')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.companies (legal_name, registration_no, tin)
  VALUES (
    trim(p_legal_name),
    NULLIF(trim(COALESCE(p_registration_no, '')), ''),
    NULLIF(trim(COALESCE(p_tin, '')), '')
  )
  RETURNING id INTO v_company;

  INSERT INTO public.memberships (company_id, user_id, role_code, status)
  VALUES (v_company, v_user, 'owner', 'active');

  INSERT INTO public.branches (company_id, code, name, is_head_office)
  VALUES (
    v_company,
    'HQ',
    COALESCE(NULLIF(trim(p_branch_name), ''), 'Head office'),
    true
  );

  INSERT INTO public.company_settings (company_id)
  VALUES (v_company);

  PERFORM public.write_audit(
    v_company,
    'company.created',
    'company',
    v_company::text,
    NULL,
    jsonb_build_object('legal_name', trim(p_legal_name), 'base_currency', 'MYR')
  );

  RETURN v_company;
END;
$$;

CREATE OR REPLACE FUNCTION public.guard_myinvois_valid_status()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  IF NEW.lhdn_status = 'valid' AND (NEW.validated_at IS NULL OR NEW.lhdn_uuid IS NULL) THEN
    RAISE EXCEPTION 'e-Invoice cannot be marked valid before confirmed LHDN validation';
  END IF;
  IF TG_OP = 'UPDATE'
     AND OLD.lhdn_status = 'valid'
     AND NEW.lhdn_status = 'valid'
     AND NEW.validated_at IS DISTINCT FROM OLD.validated_at THEN
    RAISE EXCEPTION 'confirmed LHDN validation timestamp is immutable';
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.audit_branch_write()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  PERFORM public.write_audit(
    NEW.company_id,
    CASE WHEN TG_OP = 'INSERT' THEN 'branch.created' ELSE 'branch.updated' END,
    'branch',
    NEW.id::text,
    CASE WHEN TG_OP = 'UPDATE' THEN to_jsonb(OLD) ELSE NULL END,
    to_jsonb(NEW)
  );
  RETURN NEW;
END;
$$;

CREATE TRIGGER branches_audit
  AFTER INSERT OR UPDATE ON public.branches
  FOR EACH ROW
  EXECUTE FUNCTION public.audit_branch_write();

CREATE TRIGGER myinvois_documents_valid_guard
  BEFORE INSERT OR UPDATE ON public.myinvois_documents
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_myinvois_valid_status();

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.companies ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.branches ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.permissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.role_permissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.memberships ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.membership_branches ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.company_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.integration_credentials ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.audit_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.document_sequences ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.accounting_periods ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.myinvois_outbox ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.myinvois_exchanges ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.myinvois_documents ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON ALL TABLES IN SCHEMA public FROM PUBLIC;
GRANT USAGE ON SCHEMA public TO authenticated, anon, service_role;

GRANT SELECT ON public.permissions, public.roles, public.role_permissions TO authenticated;
GRANT SELECT, UPDATE ON public.profiles TO authenticated;
GRANT SELECT, UPDATE ON public.companies TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.branches TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.memberships TO authenticated;
GRANT SELECT, INSERT, DELETE ON public.membership_branches TO authenticated;
GRANT SELECT, UPDATE ON public.company_settings TO authenticated;
GRANT SELECT ON public.audit_events TO authenticated;
GRANT SELECT ON public.accounting_periods TO authenticated;
GRANT SELECT ON public.myinvois_documents TO authenticated;
GRANT SELECT ON public.myinvois_exchanges TO authenticated;
GRANT SELECT ON public.myinvois_outbox TO authenticated;

-- Credentials and sequences are never readable by browser roles.
REVOKE ALL ON public.integration_credentials FROM authenticated, anon;
REVOKE ALL ON public.document_sequences FROM authenticated, anon;

GRANT EXECUTE ON FUNCTION public.is_active_member(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.has_permission(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_company(text, text, text, text) TO authenticated;
REVOKE ALL ON FUNCTION public.write_audit(uuid, text, text, text, jsonb, jsonb) FROM PUBLIC, authenticated, anon;

CREATE POLICY profiles_select ON public.profiles
  FOR SELECT TO authenticated
  USING (
    id = auth.uid()
    OR EXISTS (
      SELECT 1
      FROM public.memberships mine
      JOIN public.memberships theirs ON theirs.company_id = mine.company_id
      WHERE mine.user_id = auth.uid()
        AND mine.status = 'active'
        AND theirs.user_id = profiles.id
        AND theirs.status = 'active'
    )
  );

CREATE POLICY profiles_update_own ON public.profiles
  FOR UPDATE TO authenticated
  USING (id = auth.uid())
  WITH CHECK (id = auth.uid());

CREATE POLICY companies_select ON public.companies
  FOR SELECT TO authenticated
  USING (public.is_active_member(id));

CREATE POLICY companies_update ON public.companies
  FOR UPDATE TO authenticated
  USING (public.has_permission(id, 'company.manage'))
  WITH CHECK (public.has_permission(id, 'company.manage'));

CREATE POLICY branches_select ON public.branches
  FOR SELECT TO authenticated
  USING (public.is_active_member(company_id) AND public.has_permission(company_id, 'branch.read'));

CREATE POLICY branches_insert ON public.branches
  FOR INSERT TO authenticated
  WITH CHECK (public.has_permission(company_id, 'branch.manage'));

CREATE POLICY branches_update ON public.branches
  FOR UPDATE TO authenticated
  USING (public.has_permission(company_id, 'branch.manage'))
  WITH CHECK (public.has_permission(company_id, 'branch.manage'));

CREATE POLICY permissions_select ON public.permissions
  FOR SELECT TO authenticated
  USING (true);

CREATE POLICY roles_select ON public.roles
  FOR SELECT TO authenticated
  USING (true);

CREATE POLICY role_permissions_select ON public.role_permissions
  FOR SELECT TO authenticated
  USING (true);

CREATE POLICY memberships_select ON public.memberships
  FOR SELECT TO authenticated
  USING (
    user_id = auth.uid()
    OR (
      public.is_active_member(company_id)
      AND public.has_permission(company_id, 'member.read')
    )
  );

CREATE POLICY memberships_insert ON public.memberships
  FOR INSERT TO authenticated
  WITH CHECK (public.has_permission(company_id, 'member.manage'));

CREATE POLICY memberships_update ON public.memberships
  FOR UPDATE TO authenticated
  USING (public.has_permission(company_id, 'member.manage'))
  WITH CHECK (public.has_permission(company_id, 'member.manage'));

CREATE POLICY membership_branches_select ON public.membership_branches
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.memberships m
      WHERE m.id = membership_id
        AND public.is_active_member(m.company_id)
        AND public.has_permission(m.company_id, 'member.read')
    )
  );

CREATE POLICY membership_branches_write ON public.membership_branches
  FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.memberships m
      WHERE m.id = membership_id
        AND public.has_permission(m.company_id, 'member.manage')
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1
      FROM public.memberships m
      JOIN public.branches b ON b.id = branch_id
      WHERE m.id = membership_id
        AND b.company_id = m.company_id
        AND public.has_permission(m.company_id, 'member.manage')
    )
  );

CREATE POLICY company_settings_select ON public.company_settings
  FOR SELECT TO authenticated
  USING (public.is_active_member(company_id));

CREATE POLICY company_settings_update ON public.company_settings
  FOR UPDATE TO authenticated
  USING (public.has_permission(company_id, 'settings.manage'))
  WITH CHECK (public.has_permission(company_id, 'settings.manage'));

CREATE POLICY audit_events_select ON public.audit_events
  FOR SELECT TO authenticated
  USING (
    company_id IS NOT NULL
    AND public.has_permission(company_id, 'audit.read')
  );

CREATE POLICY accounting_periods_select ON public.accounting_periods
  FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'period.read'));

CREATE POLICY myinvois_documents_select ON public.myinvois_documents
  FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'einvoice.read'));

CREATE POLICY myinvois_exchanges_select ON public.myinvois_exchanges
  FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'einvoice.read'));

CREATE POLICY myinvois_outbox_select ON public.myinvois_outbox
  FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'einvoice.read'));

-- No INSERT/UPDATE/DELETE policies for audit, exchanges, outbox, or credentials.
-- Those writes happen only through security-definer functions or the service role
-- on the server.

INSERT INTO public.schema_migrations (version)
VALUES ('202612230001_phase0_foundation'), ('202612230002_phase0_security')
ON CONFLICT (version) DO NOTHING;
