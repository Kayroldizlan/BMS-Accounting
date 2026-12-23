import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { invoicePostSchema } from "@/lib/ar/schemas";
import { postSalesInvoice } from "@/lib/ar/service";

export async function POST(
  request: Request,
  context: { params: Promise<{ id: string }> },
) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const { id } = await context.params;
  const body = await request.json().catch(() => ({}));
  const parsed = invoicePostSchema.safeParse(body ?? {});
  if (!parsed.success) {
    return NextResponse.json({ error: "Invalid invoice post payload" }, { status: 400 });
  }
  if (parsed.data.creditOverride && !parsed.data.overrideReason) {
    return NextResponse.json({ error: "Credit override reason is required" }, { status: 400 });
  }
  try {
    const journalId = await postSalesInvoice(id, parsed.data.creditOverride, parsed.data.overrideReason);
    return NextResponse.json({ id, journalId, status: "posted" });
  } catch (error) {
    return accountingError(error);
  }
}
