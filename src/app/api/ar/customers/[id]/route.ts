import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { customerUpdateSchema } from "@/lib/ar/schemas";
import { updateCustomer } from "@/lib/ar/service";

export async function GET(
  _request: Request,
  context: { params: Promise<{ id: string }> },
) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const { id } = await context.params;
  const { data, error } = await auth.supabase.from("customers").select("*").eq("id", id).maybeSingle();
  if (error) return accountingError(new Error(error.message));
  if (!data) return NextResponse.json({ error: "Customer not found" }, { status: 404 });
  return NextResponse.json({ customer: data });
}

export async function PATCH(
  request: Request,
  context: { params: Promise<{ id: string }> },
) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const { id } = await context.params;
  const parsed = customerUpdateSchema.safeParse(await request.json());
  if (!parsed.success) return NextResponse.json({ error: "Invalid customer payload" }, { status: 400 });
  try {
    await updateCustomer(id, parsed.data);
    return NextResponse.json({ id });
  } catch (error) {
    return accountingError(error);
  }
}
