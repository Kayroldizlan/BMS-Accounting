import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { statementQuerySchema } from "@/lib/ar/schemas";
import { customerStatement } from "@/lib/ar/service";

export async function GET(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const url = new URL(request.url);
  const parsed = statementQuerySchema.safeParse({
    companyId: url.searchParams.get("companyId"),
    customerId: url.searchParams.get("customerId"),
    from: url.searchParams.get("from"),
    to: url.searchParams.get("to"),
  });
  if (!parsed.success) return NextResponse.json({ error: "Invalid statement query" }, { status: 400 });
  try {
    const rows = await customerStatement(
      parsed.data.companyId,
      parsed.data.customerId,
      parsed.data.from,
      parsed.data.to,
    );
    return NextResponse.json({ statement: rows ?? [] });
  } catch (error) {
    return accountingError(error);
  }
}
