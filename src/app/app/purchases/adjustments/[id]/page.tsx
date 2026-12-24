import { notFound } from "next/navigation";

import { allocateSupplierCreditAction } from "@/app/actions/ap";
import { ActionForm } from "@/components/workspace/action-form";
import { Denied } from "@/components/workspace/denied";
import { Field, SelectField } from "@/components/workspace/field";
import { PageHeader } from "@/components/workspace/page-header";
import { StatusBadge } from "@/components/workspace/status-badge";
import { createReadClient } from "@/lib/supabase/read";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { displayMoney } from "@/lib/workspace/format";

export default async function AdjustmentDetailPage({ params }: { params: Promise<{ id: string }> }) {
  const { session, company } = await requireWorkspace();
  const { id } = await params;
  const supabase = await createReadClient();
  const { data: note } = await supabase
    .from("supplier_adjustments")
    .select("id, adjustment_number, adjustment_date, adjustment_type, status, total, outstanding_amount, supplier_id, bill_id, currency")
    .eq("company_id", company.id)
    .eq("id", id)
    .maybeSingle();
  if (!note) notFound();

  const { data: bills } = await supabase
    .from("supplier_bills")
    .select("id, bill_number, status, outstanding_amount, supplier_id, currency")
    .eq("company_id", company.id)
    .eq("supplier_id", note.supplier_id)
    .in("status", ["posted", "partially_paid", "overdue"])
    .order("supplier_invoice_date", { ascending: false });

  const eligibleBills = (bills ?? []).filter((bill) => bill.currency === note.currency && Number(bill.outstanding_amount) > 0);
  const canAllocate = hasPermission(session, "ap.payment.allocate")
    && note.adjustment_type === "supplier_credit_note"
    && note.status === "posted"
    && !note.bill_id
    && Number(note.outstanding_amount) > 0;

  return (
    <div className="space-y-6">
      <PageHeader
        title={note.adjustment_number ?? "Pelarasan pembekal"}
        description={`${note.adjustment_date} · Jumlah ${displayMoney(note.total)} · Baki ${displayMoney(note.outstanding_amount)}`}
      />
      <StatusBadge status={note.status} />
      <p className="text-sm text-muted-foreground">
        Agihan kredit hanya untuk nota kredit berdiri sendiri yang telah dipos. Agihan mengurangkan baki nota kredit dan baki bil. Ia tidak mencipta jurnal baharu kerana jurnal nota kredit sudah mengurangkan pemiutang.
      </p>
      {canAllocate && eligibleBills.length > 0 ? (
        <ActionForm action={allocateSupplierCreditAction} submitLabel="Agih kredit">
          <input type="hidden" name="id" value={note.id} />
          <p className="text-sm">Baki kredit tersedia: {displayMoney(note.outstanding_amount)}</p>
          <SelectField
            label="Bil"
            name="billId"
            options={eligibleBills.map((bill) => ({
              value: bill.id,
              label: `${bill.bill_number ?? bill.id} · ${bill.status} · baki ${displayMoney(bill.outstanding_amount)}`,
            }))}
            required
          />
          <Field label="Amaun agihan" name="amount" required />
        </ActionForm>
      ) : canAllocate ? (
        <p className="text-sm text-muted-foreground">Tiada bil dipos dengan baki untuk pembekal dan mata wang ini.</p>
      ) : !hasPermission(session, "ap.payment.allocate") ? (
        <Denied message="Anda tidak mempunyai kebenaran untuk mengagihkan kredit pembekal." />
      ) : (
        <p className="text-sm text-muted-foreground">
          Agihan tidak tersedia. Nota mesti nota kredit yang telah dipos, tidak dipautkan kepada bil, dan masih mempunyai baki.
        </p>
      )}
    </div>
  );
}
