import { invalid } from "@/lib/ar/http";
import { requireApiUser } from "@/lib/accounting/http";
import { apResult } from "@/lib/ap/route-helpers";
import { reasonSchema } from "@/lib/ap/schemas";
import { reverseSupplierAdjustment } from "@/lib/ap/service";

export async function POST(request: Request, context: { params: Promise<{ id: string }> }) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const { id } = await context.params;
  const parsed = reasonSchema.safeParse(await request.json());
  if (!parsed.success) return invalid("Invalid adjustment reversal payload");
  return apResult(() => reverseSupplierAdjustment(id, parsed.data.reason, parsed.data.idempotencyKey));
}
