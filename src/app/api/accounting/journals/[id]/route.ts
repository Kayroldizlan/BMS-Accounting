import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { draftJournalSchema } from "@/lib/accounting/schemas";
import { replaceDraftJournal } from "@/lib/accounting/service";

export async function PATCH(
  request: Request,
  context: { params: Promise<{ id: string }> },
) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const { id } = await context.params;
  const parsed = draftJournalSchema.safeParse(await request.json());
  if (!parsed.success) {
    return NextResponse.json({ error: "Invalid journal payload" }, { status: 400 });
  }

  try {
    await replaceDraftJournal(id, parsed.data);
    return NextResponse.json({ id });
  } catch (error) {
    return accountingError(error);
  }
}
