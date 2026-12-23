import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { fulfilmentReverseSchema } from "@/lib/ar/schemas";
import { reverseSalesOrderFulfilment } from "@/lib/ar/service";

export async function POST(
  request: Request,
  context: { params: Promise<{ id: string; fulfilmentId: string }> },
) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const { fulfilmentId } = await context.params;
  const parsed = fulfilmentReverseSchema.safeParse(await request.json());
  if (!parsed.success) {
    return NextResponse.json({ error: "Invalid fulfilment reversal payload" }, { status: 400 });
  }
  try {
    await reverseSalesOrderFulfilment(fulfilmentId, parsed.data.reason);
    return NextResponse.json({ id: fulfilmentId, status: "reversed" });
  } catch (error) {
    return accountingError(error);
  }
}
