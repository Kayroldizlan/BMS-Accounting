import { apUpdated } from "@/lib/ap/route-helpers";
import { submitPurchaseRequisition } from "@/lib/ap/service";

export async function POST(_request: Request, context: { params: Promise<{ id: string }> }) {
  const { id } = await context.params;
  return apUpdated(id, () => submitPurchaseRequisition(id));
}
