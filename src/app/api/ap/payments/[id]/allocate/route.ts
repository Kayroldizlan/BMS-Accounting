import { NextResponse } from "next/server";

import { requireApiUser } from "@/lib/accounting/http";
import { apFailure } from "@/lib/ap/http";
import { apOutcomeStatus } from "@/lib/ap/response";
import { allocationSchema } from "@/lib/ap/schemas";
import { allocateSupplierPayment } from "@/lib/ap/service";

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
    const result = await allocateSupplierPayment(id, parsed.data) as { outcome?: string };
    return NextResponse.json(result, { status: apOutcomeStatus(result?.outcome) });
  } catch (error) {
    return apFailure(error);
  }
}
