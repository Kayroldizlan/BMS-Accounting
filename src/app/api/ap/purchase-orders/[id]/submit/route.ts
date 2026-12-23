import { apUpdated } from "@/lib/ap/route-helpers";
import { submitPurchaseOrder } from "@/lib/ap/service";

export async function POST(_request: Request, context: { params: Promise<{ id: string }> }) {
  const { id } = await context.params;
  return apUpdated(id, () => submitPurchaseOrder(id));
}
