import { NextResponse } from "next/server";

import { requireApiUser } from "@/lib/accounting/http";
import { apFailure } from "@/lib/ap/http";
import { agingSchema } from "@/lib/ap/schemas";
import { apAging } from "@/lib/ap/service";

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
    return NextResponse.json({ aging: rows });
  } catch (error) {
    return apFailure(error);
  }
}
