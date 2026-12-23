import { NextResponse } from "next/server";

import { readPublicEnv } from "@/lib/env";
import { createClient } from "@/lib/supabase/server";

export async function requireApiUser() {
  if (!readPublicEnv().configured) {
    return { error: NextResponse.json({ error: "Supabase is not configured" }, { status: 503 }) };
  }
  const supabase = await createClient();
  const { data } = await supabase.auth.getClaims();
  if (!data?.claims?.sub) {
    return { error: NextResponse.json({ error: "Authentication required" }, { status: 401 }) };
  }
  return { supabase };
}

export function accountingError(error: unknown) {
  const message = error instanceof Error ? error.message : "Accounting request failed";
  const status = message.includes("permission denied") || message.includes("Authentication")
    ? 403
    : message.includes("idempotency conflict")
      ? 409
      : 400;
  return NextResponse.json({ error: message }, { status });
}
