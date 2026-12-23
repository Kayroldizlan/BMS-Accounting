import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { generalLedger } from "@/lib/accounting/service";

export async function GET(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const url = new URL(request.url);
  const companyId = url.searchParams.get("companyId");
  if (!companyId) {
    return NextResponse.json({ error: "companyId is required" }, { status: 400 });
  }
  try {
    const rows = await generalLedger({
      companyId,
      accountId: url.searchParams.get("accountId") ?? undefined,
      from: url.searchParams.get("from") ?? undefined,
      to: url.searchParams.get("to") ?? undefined,
      fiscalYearId: url.searchParams.get("fiscalYearId") ?? undefined,
      fiscalPeriodId: url.searchParams.get("fiscalPeriodId") ?? undefined,
      journalNumber: url.searchParams.get("journalNumber") ?? undefined,
      sourceType: url.searchParams.get("sourceType") ?? undefined,
    });
    return NextResponse.json({ rows });
  } catch (error) {
    return accountingError(error);
  }
}
