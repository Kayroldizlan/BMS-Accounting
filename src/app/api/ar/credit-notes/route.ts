import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { invalid } from "@/lib/ar/http";
import { noteCreateSchema } from "@/lib/ar/schemas";
import { createCreditNote } from "@/lib/ar/service";

export async function POST(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const parsed = noteCreateSchema.safeParse(await request.json());
  if (!parsed.success) return invalid("Invalid credit note payload");
  try {
    const id = await createCreditNote(parsed.data);
    return NextResponse.json({ id }, { status: 201 });
  } catch (error) {
    return accountingError(error);
  }
}
