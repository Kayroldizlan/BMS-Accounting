import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { myinvoisStatusQuerySchema } from "@/lib/ar/schemas";

export async function GET(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const url = new URL(request.url);
  const parsed = myinvoisStatusQuerySchema.safeParse({
    companyId: url.searchParams.get("companyId"),
    sourceType: url.searchParams.get("sourceType"),
    sourceId: url.searchParams.get("sourceId"),
    environment: url.searchParams.get("environment") ?? "sandbox",
  });
  if (!parsed.success) return NextResponse.json({ error: "Invalid MyInvois status query" }, { status: 400 });

  const { data, error } = await auth.supabase
    .from("ar_myinvois_submissions")
    .select("id, status, submission_uid, lhdn_uuid, long_id, validation_url, attempt_count, last_error")
    .eq("company_id", parsed.data.companyId)
    .eq("source_type", parsed.data.sourceType)
    .eq("source_id", parsed.data.sourceId)
    .eq("environment", parsed.data.environment)
    .maybeSingle();
  if (error) return accountingError(new Error(error.message));
  return NextResponse.json({
    submission: data,
    accountingIndependent: true,
    confirmedValid: data?.status === "valid",
  });
}
