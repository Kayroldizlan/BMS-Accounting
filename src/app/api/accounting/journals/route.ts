import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { draftJournalSchema } from "@/lib/accounting/schemas";
import { createDraftJournal } from "@/lib/accounting/service";

export async function POST(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;

  const parsed = draftJournalSchema.safeParse(await request.json());
  if (!parsed.success) {
    return NextResponse.json({ error: "Invalid journal payload" }, { status: 400 });
  }

  try {
    const id = await createDraftJournal(parsed.data);
    return NextResponse.json({ id }, { status: 201 });
  } catch (error) {
    return accountingError(error);
  }
}
