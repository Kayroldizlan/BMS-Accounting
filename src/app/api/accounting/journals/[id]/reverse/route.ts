import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { reversalSchema } from "@/lib/accounting/schemas";
import { reverseJournal } from "@/lib/accounting/service";

export async function POST(
  request: Request,
  context: { params: Promise<{ id: string }> },
) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const { id } = await context.params;
  const parsed = reversalSchema.safeParse(await request.json());
  if (!parsed.success) {
    return NextResponse.json({ error: "Invalid reversal payload" }, { status: 400 });
  }
  try {
    const reversalId = await reverseJournal(id, parsed.data.reversalDate, parsed.data.reason);
    return NextResponse.json({ id: reversalId });
  } catch (error) {
    return accountingError(error);
  }
}
