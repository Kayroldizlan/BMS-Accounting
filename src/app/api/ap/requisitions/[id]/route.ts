import { invalid } from "@/lib/ar/http";
import { requireApiUser } from "@/lib/accounting/http";
import { apUpdated } from "@/lib/ap/route-helpers";
import { requisitionUpdateSchema } from "@/lib/ap/schemas";
import { updatePurchaseRequisition } from "@/lib/ap/service";

export async function PATCH(request: Request, context: { params: Promise<{ id: string }> }) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const { id } = await context.params;
  const parsed = requisitionUpdateSchema.safeParse(await request.json());
  if (!parsed.success) return invalid("Invalid purchase requisition payload");
  return apUpdated(id, () => updatePurchaseRequisition(id, parsed.data));
}
