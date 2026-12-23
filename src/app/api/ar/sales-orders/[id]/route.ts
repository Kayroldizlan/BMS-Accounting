import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { formatMoney, parseMoney } from "@/lib/accounting/money";

export async function GET(
  _request: Request,
  context: { params: Promise<{ id: string }> },
) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const { id } = await context.params;
  const { data, error } = await auth.supabase.from("sales_orders").select("*").eq("id", id).maybeSingle();
  if (error) return accountingError(new Error(error.message));
  if (!data) return NextResponse.json({ error: "Sales order not found" }, { status: 404 });
  const lines = await auth.supabase.from("sales_order_lines").select("*").eq("order_id", id).order("line_number");
  const fulfilments = await auth.supabase
    .from("sales_order_fulfilments")
    .select("id, fulfilment_number, fulfilment_date, status")
    .eq("order_id", id)
    .order("fulfilment_date");
  return NextResponse.json({
    salesOrder: data,
    lines: (lines.data ?? []).map((line) => ({
      ...line,
      remainingQuantity: formatMoney(parseMoney(String(line.quantity)) - parseMoney(String(line.fulfilled_quantity))),
    })),
    fulfilments: fulfilments.data ?? [],
  });
}
