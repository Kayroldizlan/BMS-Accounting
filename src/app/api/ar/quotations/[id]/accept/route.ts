import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { acceptQuotation, convertQuotation } from "@/lib/ar/service";

export async function POST(
  request: Request,
  context: { params: Promise<{ id: string }> },
) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const { id } = await context.params;
  const body = (await request.json().catch(() => ({}))) as { convert?: boolean };
  try {
    await acceptQuotation(id);
    const orderId = body.convert ? await convertQuotation(id) : null;
    return NextResponse.json({ id, status: "accepted", orderId });
  } catch (error) {
    return accountingError(error);
  }
}
