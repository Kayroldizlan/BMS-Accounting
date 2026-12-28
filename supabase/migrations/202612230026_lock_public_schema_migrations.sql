-- Close client access to the application migration stamp table.
-- Runtime code does not read or write public.schema_migrations.
-- Existing migration files insert version stamps as the table owner.
-- This migration does not change table rows.
-- The official Supabase ledger supabase_migrations.schema_migrations is not modified.

ALTER TABLE public.schema_migrations ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.schema_migrations FROM PUBLIC;
REVOKE ALL ON TABLE public.schema_migrations FROM anon;
REVOKE ALL ON TABLE public.schema_migrations FROM authenticated;
