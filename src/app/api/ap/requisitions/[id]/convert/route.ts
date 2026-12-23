import { invalid } from "@/lib/ar/http";
import { requireApiUser } from "@/lib/accounting/http";
import { apResult } from "@/lib/ap/route-helpers";
import { convertRequisitionSchema } from "@/lib/ap/schemas";
import { convertPurchaseRequisition } from "@/lib/ap/service";

export async function POST(request: Request, context: { params: Promise<{ id: string }> }) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const { id } = await context.params;
  const parsed = convertRequisitionSchema.safeParse(await request.json());
  if (!parsed.success) return invalid("Invalid requisition conversion payload");
  return apResult(() => convertPurchaseRequisition(id, parsed.data));
}
