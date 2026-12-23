import { createBrowserClient } from "@supabase/ssr";

import { readPublicEnv } from "@/lib/env";

export function createClient() {
  const env = readPublicEnv();
  if (!env.supabaseUrl || !env.supabasePublishableKey) {
    throw new Error("Supabase public configuration is missing");
  }
  return createBrowserClient(env.supabaseUrl, env.supabasePublishableKey);
}
