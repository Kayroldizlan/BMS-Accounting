import { invalid } from "@/lib/ar/http";
import { apCreated } from "@/lib/ap/route-helpers";
import { requisitionCreateSchema } from "@/lib/ap/schemas";
import { createPurchaseRequisition } from "@/lib/ap/service";
import { requireApiUser } from "@/lib/accounting/http";

export async function POST(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const parsed = requisitionCreateSchema.safeParse(await request.json());
  if (!parsed.success) return invalid("Invalid purchase requisition payload");
  return apCreated(() => createPurchaseRequisition(parsed.data));
}
