import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { postDebitNote } from "@/lib/ar/service";

export async function POST(
  _request: Request,
  context: { params: Promise<{ id: string }> },
) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const { id } = await context.params;
  try {
    const journalId = await postDebitNote(id);
    return NextResponse.json({ id, journalId, status: "posted" });
  } catch (error) {
    return accountingError(error);
  }
}
