import { NextResponse } from "next/server";

import { requireApiUser } from "@/lib/accounting/http";
import { apFailure } from "@/lib/ap/http";
import { companyIdFrom, invalid } from "@/lib/ar/http";
import { supplierCreateSchema } from "@/lib/ap/schemas";
import { createSupplier } from "@/lib/ap/service";

export async function GET(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const companyId = companyIdFrom(request);
  if (!companyId) return invalid("companyId is required");
  const query = new URL(request.url).searchParams.get("q");
  let builder = auth.supabase
    .from("suppliers")
    .select("id, supplier_code, registered_name, trading_name, status, currency, tin")
    .eq("company_id", companyId)
    .order("supplier_code");
  if (query) builder = builder.ilike("registered_name", `%${query}%`);
  const { data, error } = await builder;
  if (error) return apFailure(new Error(error.message));
  return NextResponse.json({ suppliers: data ?? [] });
}

export async function POST(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const parsed = supplierCreateSchema.safeParse(await request.json());
  if (!parsed.success) return invalid("Invalid supplier payload");
  try {
    const id = await createSupplier(parsed.data);
    return NextResponse.json({ outcome: "created", id }, { status: 201 });
  } catch (error) {
    return apFailure(error);
  }
}
