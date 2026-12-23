import { invalid } from "@/lib/ar/http";
import { requireApiUser } from "@/lib/accounting/http";
import { apCreated } from "@/lib/ap/route-helpers";
import { openingImportSchema } from "@/lib/ap/schemas";
import { importSupplierOpenings } from "@/lib/ap/service";

export async function POST(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const parsed = openingImportSchema.safeParse(await request.json());
  if (!parsed.success) return invalid("Invalid supplier opening payload");
  return apCreated(() => importSupplierOpenings(parsed.data));
}
