import { NextResponse } from "next/server";

import { requireApiUser } from "@/lib/accounting/http";
import { apFailure } from "@/lib/ap/http";
import { invalid } from "@/lib/ar/http";
import { paymentCreateSchema } from "@/lib/ap/schemas";
import { createSupplierPayment } from "@/lib/ap/service";

export async function POST(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const parsed = paymentCreateSchema.safeParse(await request.json());
  if (!parsed.success) return invalid("Invalid supplier payment payload");
  try {
    const id = await createSupplierPayment(parsed.data);
    return NextResponse.json({ outcome: "created", id }, { status: 201 });
  } catch (error) {
    return apFailure(error);
  }
}
