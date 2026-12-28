import { NextResponse } from "next/server";

import { readPublicEnv } from "@/lib/env";

export const dynamic = "force-dynamic";

/** Liveness probe for a host. Reports configuration presence only. */
export function GET() {
  const configured = readPublicEnv().configured;
  return NextResponse.json({ status: configured ? "ok" : "unconfigured" }, { status: configured ? 200 : 503 });
}
