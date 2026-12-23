import { invalid } from "@/lib/ar/http";
import { requireApiUser } from "@/lib/accounting/http";
import { apResult } from "@/lib/ap/route-helpers";
import { postSchema } from "@/lib/ap/schemas";
import { postSupplierAdjustment } from "@/lib/ap/service";

export async function POST(request: Request, context: { params: Promise<{ id: string }> }) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const { id } = await context.params;
  const parsed = postSchema.safeParse(await request.json().catch(() => ({})));
  if (!parsed.success) return invalid("Invalid adjustment post payload");
  return apResult(() => postSupplierAdjustment(id, parsed.data.idempotencyKey));
}
