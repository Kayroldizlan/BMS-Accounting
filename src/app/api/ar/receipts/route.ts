import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { companyIdFrom, invalid } from "@/lib/ar/http";
import { receiptCreateSchema } from "@/lib/ar/schemas";
import { createReceipt } from "@/lib/ar/service";

export async function GET(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const companyId = companyIdFrom(request);
  if (!companyId) return invalid("companyId is required");
  const { data, error } = await auth.supabase
    .from("customer_receipts")
    .select("id, receipt_number, customer_id, receipt_date, method, amount, unallocated_amount, status")
    .eq("company_id", companyId)
    .order("receipt_date", { ascending: false });
  if (error) return accountingError(new Error(error.message));
  return NextResponse.json({ receipts: data ?? [] });
}

export async function POST(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const parsed = receiptCreateSchema.safeParse(await request.json());
  if (!parsed.success) return invalid("Invalid receipt payload");
  try {
    const id = await createReceipt(parsed.data);
    return NextResponse.json({ id }, { status: 201 });
  } catch (error) {
    return accountingError(error);
  }
}
