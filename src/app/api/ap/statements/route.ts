import { NextResponse } from "next/server";

import { requireApiUser } from "@/lib/accounting/http";
import { apFailure } from "@/lib/ap/http";
import { statementSchema } from "@/lib/ap/schemas";
import { supplierStatement } from "@/lib/ap/service";

export async function GET(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const params = new URL(request.url).searchParams;
  const parsed = statementSchema.safeParse({
    companyId: params.get("companyId"),
    supplierId: params.get("supplierId"),
    from: params.get("from"),
    to: params.get("to"),
  });
  if (!parsed.success) return NextResponse.json({ error: "Invalid statement query" }, { status: 400 });
  try {
    const rows = await supplierStatement(parsed.data.companyId, parsed.data.supplierId, parsed.data.from, parsed.data.to);
    return NextResponse.json({ statement: rows });
  } catch (error) {
    return apFailure(error);
  }
}
