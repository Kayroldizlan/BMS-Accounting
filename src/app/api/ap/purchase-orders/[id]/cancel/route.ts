import { invalid } from "@/lib/ar/http";
import { requireApiUser } from "@/lib/accounting/http";
import { apUpdated } from "@/lib/ap/route-helpers";
import { reasonSchema } from "@/lib/ap/schemas";
import { cancelPurchaseOrder } from "@/lib/ap/service";

export async function POST(request: Request, context: { params: Promise<{ id: string }> }) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const { id } = await context.params;
  const parsed = reasonSchema.safeParse(await request.json());
  if (!parsed.success) return invalid("Invalid purchase order cancellation payload");
  return apUpdated(id, () => cancelPurchaseOrder(id, parsed.data.reason));
}
