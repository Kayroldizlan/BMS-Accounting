import { invalid } from "@/lib/ar/http";
import { requireApiUser } from "@/lib/accounting/http";
import { apResult } from "@/lib/ap/route-helpers";
import { creditAllocationSchema } from "@/lib/ap/schemas";
import { allocateSupplierCredit } from "@/lib/ap/service";

export async function POST(request: Request, context: { params: Promise<{ id: string }> }) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const { id } = await context.params;
  const parsed = creditAllocationSchema.safeParse(await request.json());
  if (!parsed.success) return invalid("Invalid credit allocation payload");
  return apResult(() => allocateSupplierCredit(id, parsed.data));
}
