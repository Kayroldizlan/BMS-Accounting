import { NextResponse } from "next/server";

import { accountingError, requireApiUser } from "@/lib/accounting/http";
import { myinvoisSubmitSchema } from "@/lib/ar/schemas";
import { prepareMyInvoisDocument } from "@/lib/ar/myinvois";
import { queueMyInvois } from "@/lib/ar/service";

export async function POST(request: Request) {
  const auth = await requireApiUser();
  if (auth.error) return auth.error;
  const parsed = myinvoisSubmitSchema.safeParse(await request.json());
  if (!parsed.success) return NextResponse.json({ error: "Invalid MyInvois payload" }, { status: 400 });

  try {
    if (parsed.data.sourceType === "sales_invoice") {
      const { data: invoice } = await auth.supabase
        .from("sales_invoices")
        .select("id, status, invoice_number, customer_id")
        .eq("id", parsed.data.sourceId)
        .eq("company_id", parsed.data.companyId)
        .maybeSingle();
      if (!invoice || !["posted", "partially_paid", "paid", "overdue", "credited"].includes(invoice.status)) {
        return NextResponse.json({ error: "Only a posted invoice can be queued for MyInvois" }, { status: 400 });
      }
    }

    const prepared = await prepareMyInvoisDocument(
      parsed.data.companyId,
      parsed.data.sourceType,
      parsed.data.sourceId,
    );
    const id = await queueMyInvois(
      parsed.data.companyId,
      parsed.data.sourceType,
      parsed.data.sourceId,
      parsed.data.environment,
    );
    return NextResponse.json({
      id,
      status: "queued",
      liveSubmit: false,
      codeNumber: prepared.envelope.documents[0]?.codeNumber,
      documentHash: prepared.envelope.documents[0]?.documentHash,
      message: "Submission is queued. Live LHDN submission is disabled in this phase.",
    });
  } catch (error) {
    return accountingError(error);
  }
}
