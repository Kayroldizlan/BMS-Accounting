import { invalid } from "@/lib/ar/http";
import { requireApiUser } from "@/lib/accounting/http";
import { apUpdated } from "@/lib/ap/route-helpers";
import { purchaseOrderUpdateSchema } from "@/lib/ap/schemas";
import { updatePurchaseOrder } from "@/lib/ap/service";

export async function PATCH(request: Request, context: { params: Promise<{ id: string }> }) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const { id } = await context.params;
  const parsed = purchaseOrderUpdateSchema.safeParse(await request.json());
  if (!parsed.success) return invalid("Invalid purchase order payload");
  return apUpdated(id, () => updatePurchaseOrder(id, parsed.data));
}
