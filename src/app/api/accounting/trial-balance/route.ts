import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { trialBalance } from "@/lib/accounting/service";

export async function GET(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const url = new URL(request.url);
  const companyId = url.searchParams.get("companyId");
  if (!companyId) {
    return NextResponse.json({ error: "companyId is required" }, { status: 400 });
  }
  try {
    const rows = await trialBalance({
      companyId,
      asOf: url.searchParams.get("asOf") ?? undefined,
      fiscalPeriodId: url.searchParams.get("fiscalPeriodId") ?? undefined,
      comparePeriodId: url.searchParams.get("comparePeriodId") ?? undefined,
    });
    return NextResponse.json({ rows });
  } catch (error) {
    return accountingError(error);
  }
}
