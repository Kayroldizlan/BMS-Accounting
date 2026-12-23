import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { companyIdFrom, invalid } from "@/lib/ar/http";
import { invoiceCreateSchema } from "@/lib/ar/schemas";
import { createSalesInvoice } from "@/lib/ar/service";

export async function GET(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const companyId = companyIdFrom(request);
  if (!companyId) return invalid("companyId is required");
  const { data, error } = await auth.supabase
    .from("sales_invoices")
    .select("id, invoice_number, customer_id, invoice_date, due_date, status, total, outstanding_amount, currency")
    .eq("company_id", companyId)
    .order("invoice_date", { ascending: false });
  if (error) return accountingError(new Error(error.message));
  return NextResponse.json({ invoices: data ?? [] });
}

export async function POST(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const parsed = invoiceCreateSchema.safeParse(await request.json());
  if (!parsed.success) return invalid("Invalid invoice payload");
  try {
    const id = await createSalesInvoice(parsed.data);
    return NextResponse.json({ id }, { status: 201 });
  } catch (error) {
    return accountingError(error);
  }
}
