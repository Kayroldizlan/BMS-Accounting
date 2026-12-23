import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { cancelDraftJournal } from "@/lib/accounting/service";

export async function POST(
  _request: Request,
  context: { params: Promise<{ id: string }> },
) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const { id } = await context.params;
  try {
    await cancelDraftJournal(id);
    return NextResponse.json({ id, status: "cancelled" });
  } catch (error) {
    return accountingError(error);
  }
}
