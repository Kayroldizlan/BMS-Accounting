import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { agingQuerySchema } from "@/lib/ar/schemas";
import { arAging } from "@/lib/ar/service";

export async function GET(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const url = new URL(request.url);
  const parsed = agingQuerySchema.safeParse({
    companyId: url.searchParams.get("companyId"),
    asOf: url.searchParams.get("asOf"),
  });
  if (!parsed.success) return NextResponse.json({ error: "Invalid aging query" }, { status: 400 });
  try {
    const rows = await arAging(parsed.data.companyId, parsed.data.asOf);
    return NextResponse.json({ aging: rows ?? [] });
  } catch (error) {
    return accountingError(error);
  }
}
