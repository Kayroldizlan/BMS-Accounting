import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { fulfilmentHttpResponse, parseFulfilmentResult } from "@/lib/ar/fulfilment-response";
import { fulfilmentSchema } from "@/lib/ar/schemas";
import { fulfilSalesOrder } from "@/lib/ar/service";

export async function POST(
  request: Request,
  context: { params: Promise<{ id: string }> },
) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const { id } = await context.params;
  const parsed = fulfilmentSchema.safeParse(await request.json());
  if (!parsed.success) {
    return NextResponse.json({ error: "Invalid fulfilment payload" }, { status: 400 });
  }
  try {
    const result = parseFulfilmentResult(
      await fulfilSalesOrder(id, parsed.data.fulfilmentDate, parsed.data.lines, parsed.data.idempotencyKey),
    );
    const response = fulfilmentHttpResponse(result);
    return NextResponse.json(response.body, { status: response.status });
  } catch (error) {
    return accountingError(error);
  }
}
