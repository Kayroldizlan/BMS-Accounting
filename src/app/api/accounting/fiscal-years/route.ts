import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { fiscalYearSchema } from "@/lib/accounting/schemas";
import { createFiscalYear } from "@/lib/accounting/service";

export async function POST(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const parsed = fiscalYearSchema.safeParse(await request.json());
  if (!parsed.success) {
    return NextResponse.json({ error: "Invalid fiscal year payload" }, { status: 400 });
  }
  try {
    const id = await createFiscalYear(parsed.data.companyId, parsed.data.startYear);
    return NextResponse.json({ id }, { status: 201 });
  } catch (error) {
    return accountingError(error);
  }
}
