import { createClient } from "@/lib/supabase/server";
import { hasDemoCookie, isLocalDemoAuthEnabled } from "@/lib/demo/auth";
import { readPublicEnv } from "@/lib/env";

export async function isDemoReadSession(): Promise<boolean> {
  if (!isLocalDemoAuthEnabled() || !(await hasDemoCookie())) return false;
  if (!readPublicEnv().configured) return true;

  const supabase = await createClient();
  const { data } = await supabase.auth.getClaims();
  return !data?.claims?.sub;
}

export async function rejectDemoWrite(): Promise<void> {
  if (await isDemoReadSession()) {
    throw new Error("Demo mode is read-only.");
  }
}
