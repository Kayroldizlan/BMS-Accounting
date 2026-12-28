import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { myinvoisSubmitSchema } from "@/lib/ar/schemas";
import { submitToMyInvois } from "@/lib/myinvois/service";

export const maxDuration = 60;

export async function POST(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const parsed = myinvoisSubmitSchema.safeParse(await request.json().catch(() => null));
  if (!parsed.success) return NextResponse.json({ error: "Invalid MyInvois payload" }, { status: 400 });

  try {
    const { companyId, sourceType, sourceId, environment } = parsed.data;
    const id = await submitToMyInvois(companyId, sourceType, sourceId, environment);
    const { data } = await auth.supabase.from("ar_myinvois_submissions").select("status, last_error").eq("id", id).maybeSingle();
    return NextResponse.json({ id, status: data?.status ?? "queued", error: data?.last_error ?? null, liveSubmit: true });
  } catch (error) {
    return accountingError(error);
  }
}
