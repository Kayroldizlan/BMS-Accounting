import { NextResponse } from "next/server";

import { readServerEnv } from "@/lib/env";
import { cronAuthorized } from "@/lib/myinvois/cron";
import { processMyInvoisQueue } from "@/lib/myinvois/runtime";

export const maxDuration = 120;

async function run(request: Request) {
  const secret = readServerEnv().CRON_SECRET;
  if (!secret) return NextResponse.json({ error: "CRON_SECRET is not configured" }, { status: 503 });
  if (!cronAuthorized(request.headers.get("authorization"), secret)) {
    return NextResponse.json({ error: "Unauthorized" }, { status: 401 });
  }
  try {
    return NextResponse.json(await processMyInvoisQueue({ limit: 20, budgetMs: 50_000 }));
  } catch {
    console.error("Scheduled MyInvois processing failed");
    return NextResponse.json({ error: "MyInvois processing failed" }, { status: 500 });
  }
}

export const GET = run;
export const POST = run;
