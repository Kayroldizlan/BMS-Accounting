import { apResult } from "@/lib/ap/route-helpers";
import { unallocateSupplierPayment } from "@/lib/ap/service";

export async function POST(
  _request: Request,
  context: { params: Promise<{ id: string; allocationId: string }> },
) {
  const { allocationId } = await context.params;
  return apResult(() => unallocateSupplierPayment(allocationId));
}
