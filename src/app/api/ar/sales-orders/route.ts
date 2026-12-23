import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { companyIdFrom, invalid } from "@/lib/ar/http";
import { orderCreateSchema } from "@/lib/ar/schemas";
import { createSalesOrder } from "@/lib/ar/service";

export async function GET(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const companyId = companyIdFrom(request);
  if (!companyId) return invalid("companyId is required");
  const { data, error } = await auth.supabase
    .from("sales_orders")
    .select("id, order_number, customer_id, order_date, status, quotation_id")
    .eq("company_id", companyId)
    .order("order_date", { ascending: false });
  if (error) return accountingError(new Error(error.message));
  return NextResponse.json({ salesOrders: data ?? [] });
}

export async function POST(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const parsed = orderCreateSchema.safeParse(await request.json());
  if (!parsed.success) return invalid("Invalid sales order payload");
  try {
    const id = await createSalesOrder(parsed.data);
    return NextResponse.json({ id }, { status: 201 });
  } catch (error) {
    return accountingError(error);
  }
}
