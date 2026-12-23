import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { companyIdFrom, invalid } from "@/lib/ar/http";
import { customerCreateSchema } from "@/lib/ar/schemas";
import { createCustomer } from "@/lib/ar/service";

export async function GET(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const companyId = companyIdFrom(request);
  if (!companyId) return invalid("companyId is required");
  const { data, error } = await auth.supabase
    .from("customers")
    .select("id, customer_code, name, customer_type, residency, status, currency, tin")
    .eq("company_id", companyId)
    .order("customer_code");
  if (error) return accountingError(new Error(error.message));
  return NextResponse.json({ customers: data ?? [] });
}

export async function POST(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const parsed = customerCreateSchema.safeParse(await request.json());
  if (!parsed.success) return invalid("Invalid customer payload");
  try {
    const id = await createCustomer(parsed.data);
    return NextResponse.json({ id }, { status: 201 });
  } catch (error) {
    return accountingError(error);
  }
}
