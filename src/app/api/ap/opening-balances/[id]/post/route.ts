import { apResult } from "@/lib/ap/route-helpers";
import { postSupplierOpenings } from "@/lib/ap/service";

export async function POST(_request: Request, context: { params: Promise<{ id: string }> }) {
  const { id } = await context.params;
  return apResult(() => postSupplierOpenings(id));
}
