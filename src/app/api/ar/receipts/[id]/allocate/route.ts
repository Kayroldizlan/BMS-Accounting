import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { allocationSchema } from "@/lib/ar/schemas";
import { allocateReceipt } from "@/lib/ar/service";

export async function POST(
  request: Request,
  context: { params: Promise<{ id: string }> },
) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const { id } = await context.params;
  const parsed = allocationSchema.safeParse(await request.json());
  if (!parsed.success) return NextResponse.json({ error: "Invalid allocation payload" }, { status: 400 });
  try {
    const allocationId = await allocateReceipt(id, parsed.data.invoiceId, parsed.data.amount);
    return NextResponse.json({ id: allocationId });
  } catch (error) {
    return accountingError(error);
  }
}
