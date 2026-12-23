-- Supabase Storage policies for company documents.
-- Apply only on a Supabase project. Local PostgreSQL tests skip this file when
-- the storage schema is absent. No production bucket is created by this repo
-- until a project owner approves the migration.

INSERT INTO storage.buckets (id, name, public)
VALUES ('company-documents', 'company-documents', false)
ON CONFLICT (id) DO NOTHING;

CREATE POLICY company_documents_select
  ON storage.objects
  FOR SELECT
  TO authenticated
  USING (
    bucket_id = 'company-documents'
    AND public.is_active_member((storage.foldername(name))[1]::uuid)
  );

CREATE POLICY company_documents_insert
  ON storage.objects
  FOR INSERT
  TO authenticated
  WITH CHECK (
    bucket_id = 'company-documents'
    AND public.has_permission((storage.foldername(name))[1]::uuid, 'settings.manage')
  );
