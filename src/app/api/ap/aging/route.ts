import { NextResponse } from "next/server";

import { requireApiUser } from "@/lib/accounting/http";
import { apFailure } from "@/lib/ap/http";
import { agingSchema } from "@/lib/ap/schemas";
import { apAging, apAgingDetail, apReconciliation } from "@/lib/ap/service";

export async function GET(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const params = new URL(request.url).searchParams;
  const parsed = agingSchema.safeParse({
    companyId: params.get("companyId"),
    asOf: params.get("asOf"),
  });
  if (!parsed.success) return NextResponse.json({ error: "Invalid aging query" }, { status: 400 });
  try {
    const rows = await apAging(parsed.data.companyId, parsed.data.asOf);
    const details = await apAgingDetail(parsed.data.companyId, parsed.data.asOf);
    const reconciliation = await apReconciliation(parsed.data.companyId, parsed.data.asOf) as {
      reconciliation_status?: string;
    };
    return NextResponse.json({
      aging: rows,
      details,
      reconciliation,
      outcome: reconciliation?.reconciliation_status === "failed" ? "rejected" : "posted",
    }, { status: reconciliation?.reconciliation_status === "failed" ? 422 : 200 });
  } catch (error) {
    return apFailure(error);
  }
}
