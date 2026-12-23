import { invalid } from "@/lib/ar/http";
import { requireApiUser } from "@/lib/accounting/http";
import { apCreated } from "@/lib/ap/route-helpers";
import { purchaseOrderCreateSchema } from "@/lib/ap/schemas";
import { createPurchaseOrder } from "@/lib/ap/service";

export async function POST(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const parsed = purchaseOrderCreateSchema.safeParse(await request.json());
  if (!parsed.success) return invalid("Invalid purchase order payload");
  return apCreated(() => createPurchaseOrder(parsed.data));
}
