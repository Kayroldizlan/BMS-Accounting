import { NextResponse } from "next/server";

import { requireApiUser } from "@/lib/accounting/http";
import { apFailure } from "@/lib/ap/http";
import { supplierUpdateSchema } from "@/lib/ap/schemas";
import { updateSupplier } from "@/lib/ap/service";

export async function GET(
  _request: Request,
  context: { params: Promise<{ id: string }> },
) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const { id } = await context.params;
  const { data, error } = await auth.supabase.from("suppliers").select("*").eq("id", id).maybeSingle();
  if (error) return apFailure(new Error(error.message));
  if (!data) return NextResponse.json({ outcome: "not_found", error: "Supplier not found" }, { status: 404 });
  return NextResponse.json({ supplier: data });
}

export async function PATCH(
  request: Request,
  context: { params: Promise<{ id: string }> },
) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const { id } = await context.params;
  const parsed = supplierUpdateSchema.safeParse(await request.json());
  if (!parsed.success) return NextResponse.json({ error: "Invalid supplier payload" }, { status: 400 });
  try {
    await updateSupplier(id, parsed.data);
    return NextResponse.json({ outcome: "updated", id });
  } catch (error) {
    return apFailure(error);
  }
}
