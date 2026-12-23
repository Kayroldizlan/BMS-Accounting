import { NextResponse } from "next/server";

import { requireApiUser } from "@/lib/accounting/http";
import { apFailure } from "@/lib/ap/http";
import { apOutcomeStatus } from "@/lib/ap/response";
import { postSchema } from "@/lib/ap/schemas";
import { postSupplierPayment } from "@/lib/ap/service";

export async function POST(
  request: Request,
  context: { params: Promise<{ id: string }> },
) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const { id } = await context.params;
  const parsed = postSchema.safeParse(await request.json().catch(() => ({})));
  if (!parsed.success) return NextResponse.json({ error: "Invalid payment post payload" }, { status: 400 });
  try {
    const result = await postSupplierPayment(id, parsed.data.idempotencyKey) as { outcome?: string };
    return NextResponse.json(result, { status: apOutcomeStatus(result?.outcome) });
  } catch (error) {
    return apFailure(error);
  }
}
