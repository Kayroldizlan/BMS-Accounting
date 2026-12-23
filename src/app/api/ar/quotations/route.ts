import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { companyIdFrom, invalid } from "@/lib/ar/http";
import { quotationCreateSchema } from "@/lib/ar/schemas";
import { createQuotation } from "@/lib/ar/service";

export async function GET(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const companyId = companyIdFrom(request);
  if (!companyId) return invalid("companyId is required");
  const { data, error } = await auth.supabase
    .from("sales_quotations")
    .select("id, quotation_number, customer_id, quotation_date, expiry_date, status, total")
    .eq("company_id", companyId)
    .order("quotation_date", { ascending: false });
  if (error) return accountingError(new Error(error.message));
  return NextResponse.json({ quotations: data ?? [] });
}

export async function POST(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const parsed = quotationCreateSchema.safeParse(await request.json());
  if (!parsed.success) return invalid("Invalid quotation payload");
  try {
    const id = await createQuotation(parsed.data);
    return NextResponse.json({ id }, { status: 201 });
  } catch (error) {
    return accountingError(error);
  }
}
