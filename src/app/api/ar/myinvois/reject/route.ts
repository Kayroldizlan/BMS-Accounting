import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { myinvoisRejectSchema } from "@/lib/ar/schemas";
import { rejectMyInvois } from "@/lib/myinvois/service";

export const maxDuration = 60;

export async function POST(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const parsed = myinvoisRejectSchema.safeParse(await request.json().catch(() => null));
  if (!parsed.success) return NextResponse.json({ error: "Invalid MyInvois rejection" }, { status: 400 });

  try {
    const { companyId, environment, uuid, reason } = parsed.data;
    const id = await rejectMyInvois(companyId, environment, uuid, reason);
    const { data } = await auth.supabase.from("myinvois_rejections").select("status, last_error").eq("id", id).maybeSingle();
    return NextResponse.json({ id, status: data?.status ?? "pending", error: data?.last_error ?? null });
  } catch (error) {
    return accountingError(error);
  }
}
