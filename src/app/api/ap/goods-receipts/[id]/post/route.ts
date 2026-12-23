import { invalid } from "@/lib/ar/http";
import { requireApiUser } from "@/lib/accounting/http";
import { apResult } from "@/lib/ap/route-helpers";
import { postSchema } from "@/lib/ap/schemas";
import { postGoodsReceipt } from "@/lib/ap/service";

export async function POST(request: Request, context: { params: Promise<{ id: string }> }) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const { id } = await context.params;
  const parsed = postSchema.safeParse(await request.json().catch(() => ({})));
  if (!parsed.success) return invalid("Invalid goods receipt post payload");
  return apResult(() => postGoodsReceipt(id, parsed.data.idempotencyKey));
}
