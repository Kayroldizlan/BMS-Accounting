import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { myinvoisActionSchema } from "@/lib/ar/schemas";
import { actOnMyInvois } from "@/lib/myinvois/service";

export const maxDuration = 60;

export async function POST(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const parsed = myinvoisActionSchema.safeParse(await request.json().catch(() => null));
  if (!parsed.success) return NextResponse.json({ error: "Invalid MyInvois action" }, { status: 400 });

  try {
    const { submissionId, action, reason } = parsed.data;
    await actOnMyInvois(submissionId, action, reason);
    const { data } = await auth.supabase.from("ar_myinvois_submissions").select("status, last_error").eq("id", submissionId).maybeSingle();
    return NextResponse.json({ id: submissionId, status: data?.status ?? null, error: data?.last_error ?? null });
  } catch (error) {
    return accountingError(error);
  }
}
