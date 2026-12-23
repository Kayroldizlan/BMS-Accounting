import { invalid } from "@/lib/ar/http";
import { requireApiUser } from "@/lib/accounting/http";
import { apCreated } from "@/lib/ap/route-helpers";
import { adjustmentCreateSchema } from "@/lib/ap/schemas";
import { createSupplierAdjustment } from "@/lib/ap/service";

export async function POST(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const parsed = adjustmentCreateSchema.safeParse(await request.json());
  if (!parsed.success) return invalid("Invalid supplier adjustment payload");
  return apCreated(() => createSupplierAdjustment(parsed.data));
}
