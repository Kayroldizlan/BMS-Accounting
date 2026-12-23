import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";

export async function GET(
  _request: Request,
  context: { params: Promise<{ id: string }> },
) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const { id } = await context.params;
  const { data, error } = await auth.supabase.from("sales_quotations").select("*").eq("id", id).maybeSingle();
  if (error) return accountingError(new Error(error.message));
  if (!data) return NextResponse.json({ error: "Quotation not found" }, { status: 404 });
  const lines = await auth.supabase.from("sales_quotation_lines").select("*").eq("quotation_id", id).order("line_number");
  return NextResponse.json({ quotation: data, lines: lines.data ?? [] });
}
