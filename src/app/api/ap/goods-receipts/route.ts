import { invalid } from "@/lib/ar/http";
import { requireApiUser } from "@/lib/accounting/http";
import { apCreated } from "@/lib/ap/route-helpers";
import { goodsReceiptCreateSchema } from "@/lib/ap/schemas";
import { createGoodsReceipt } from "@/lib/ap/service";

export async function POST(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const parsed = goodsReceiptCreateSchema.safeParse(await request.json());
  if (!parsed.success) return invalid("Invalid goods receipt payload");
  return apCreated(() => createGoodsReceipt(parsed.data));
}
