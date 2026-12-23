import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { parseReversalResult, reversalHttpResponse } from "@/lib/ar/fulfilment-response";
import { fulfilmentReverseSchema } from "@/lib/ar/schemas";
import { reverseSalesOrderFulfilment } from "@/lib/ar/service";

export async function POST(
  request: Request,
  context: { params: Promise<{ id: string; fulfilmentId: string }> },
) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const { id, fulfilmentId } = await context.params;
  const parsed = fulfilmentReverseSchema.safeParse(await request.json());
  if (!parsed.success) {
    return NextResponse.json({ error: "Invalid fulfilment reversal payload" }, { status: 400 });
  }

  const order = await auth.supabase.from("sales_orders").select("id, company_id").eq("id", id).maybeSingle();
  if (order.error) return accountingError(new Error(order.error.message));
  if (!order.data) {
    return NextResponse.json({ outcome: "not_found", error: "Sales order not found" }, { status: 404 });
  }

  try {
    const result = parseReversalResult(await reverseSalesOrderFulfilment(id, fulfilmentId, parsed.data.reason));
    const response = reversalHttpResponse(result);
    return NextResponse.json(response.body, { status: response.status });
  } catch (error) {
    return accountingError(error);
  }
}
