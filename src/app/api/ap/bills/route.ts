import { NextResponse } from "next/server";

import { requireApiUser } from "@/lib/accounting/http";
import { apFailure } from "@/lib/ap/http";
import { invalid } from "@/lib/ar/http";
import { billCreateSchema } from "@/lib/ap/schemas";
import { createSupplierBill } from "@/lib/ap/service";

export async function POST(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const parsed = billCreateSchema.safeParse(await request.json());
  if (!parsed.success) return invalid("Invalid supplier bill payload");
  try {
    const id = await createSupplierBill(parsed.data);
    return NextResponse.json({ outcome: "created", id }, { status: 201 });
  } catch (error) {
    return apFailure(error);
  }
}
