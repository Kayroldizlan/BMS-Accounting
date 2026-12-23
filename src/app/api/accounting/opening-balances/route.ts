import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { openingBalanceSchema } from "@/lib/accounting/schemas";
import { postOpeningBalances } from "@/lib/accounting/service";

export async function POST(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const parsed = openingBalanceSchema.safeParse(await request.json());
  if (!parsed.success) {
    return NextResponse.json({ error: "Invalid opening balance payload" }, { status: 400 });
  }
  try {
    const id = await postOpeningBalances(parsed.data);
    return NextResponse.json({ id }, { status: 201 });
  } catch (error) {
    return accountingError(error);
  }
}
