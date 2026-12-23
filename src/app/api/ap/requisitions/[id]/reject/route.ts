import { invalid } from "@/lib/ar/http";
import { requireApiUser } from "@/lib/accounting/http";
import { apUpdated } from "@/lib/ap/route-helpers";
import { decisionSchema } from "@/lib/ap/schemas";
import { approvePurchaseRequisition } from "@/lib/ap/service";

export async function POST(request: Request, context: { params: Promise<{ id: string }> }) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const { id } = await context.params;
  const parsed = decisionSchema.safeParse(await request.json().catch(() => ({})));
  if (!parsed.success) return invalid("Invalid rejection payload");
  return apUpdated(id, () => approvePurchaseRequisition(id, false, parsed.data.reason));
}
