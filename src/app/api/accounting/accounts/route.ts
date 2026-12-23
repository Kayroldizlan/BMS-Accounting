import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { accountSchema } from "@/lib/accounting/schemas";

export async function POST(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const parsed = accountSchema.safeParse(await request.json());
  if (!parsed.success) {
    return NextResponse.json({ error: "Invalid account payload" }, { status: 400 });
  }

  const { data: accountType, error: typeError } = await auth.supabase
    .from("account_types")
    .select("code, normal_balance")
    .eq("code", parsed.data.accountTypeCode)
    .maybeSingle();
  if (typeError || !accountType) {
    return NextResponse.json({ error: "Unknown account type" }, { status: 400 });
  }

  const { data, error } = await auth.supabase
    .from("chart_of_accounts")
    .insert({
      company_id: parsed.data.companyId,
      code: parsed.data.code,
      name: parsed.data.name,
      account_type_code: accountType.code,
      parent_id: parsed.data.parentId ?? null,
      normal_balance: accountType.normal_balance,
      is_control: parsed.data.isControl,
      is_postable: parsed.data.isControl ? false : parsed.data.isPostable,
    })
    .select("id")
    .single();

  if (error || !data) {
    return accountingError(new Error(error?.message ?? "Account could not be created"));
  }
  return NextResponse.json({ id: data.id }, { status: 201 });
}
