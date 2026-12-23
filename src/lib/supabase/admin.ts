import "server-only";

import { createClient } from "@supabase/supabase-js";

import { readPublicEnv, readServerEnv } from "@/lib/env";

export function createAdminClient() {
  const publicEnv = readPublicEnv();
  const serverEnv = readServerEnv();
  const secret = serverEnv.SUPABASE_SECRET_KEY || serverEnv.SUPABASE_SERVICE_ROLE_KEY;
  if (!publicEnv.supabaseUrl || !secret) {
    throw new Error("Supabase server credentials are not configured");
  }
  return createClient(publicEnv.supabaseUrl, secret, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
}
