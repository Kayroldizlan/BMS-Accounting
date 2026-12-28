import Link from "next/link";

import { createAdjustmentAction, postAdjustmentAction, reverseAdjustmentAction } from "@/app/actions/ap";
import { ActionForm } from "@/components/workspace/action-form";
import { EmptyState } from "@/components/workspace/empty-state";
import { DocumentLinesEditor } from "@/components/workspace/document-lines-editor";
import { Field, SelectField } from "@/components/workspace/field";
import { InlineAction } from "@/components/workspace/inline-action";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { t } from "@/lib/i18n/messages";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { displayMoney, todayIso } from "@/lib/workspace/format";
import { accountOptions, supplierOptions } from "@/lib/workspace/lookups";
import { companySelect } from "@/lib/workspace/query";

export default async function AdjustmentsPage() {
  const { session, company, locale } = await requireWorkspace();
  const can = (permission: string) => hasPermission(session, permission);
  const [rows, suppliers, accounts] = await Promise.all([
    companySelect<{ id: string; adjustment_number: string | null; adjustment_date: string; adjustment_type: string; status: string; total: string; outstanding_amount: string }>(
      "supplier_adjustments",
      "id, adjustment_number, adjustment_date, adjustment_type, status, total, outstanding_amount",
      company.id,
      { column: "adjustment_date" },
    ),
    supplierOptions(company.id),
    accountOptions(company.id, ["operating_expense", "cost_of_sales"]),
  ]);

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "adjustments")} description="Nota kredit pembekal mengurangkan pemiutang. Nota debit menambah pemiutang." />
      <ActionForm action={createAdjustmentAction} allowed={can("ap.adjustment.create")} submitLabel={t(locale, "create")}>
        <SelectField label="Pembekal" name="supplierId" options={suppliers} required />
        <SelectField label="Jenis" name="adjustmentType" options={[{ value: "supplier_credit_note", label: "Nota kredit" }, { value: "supplier_debit_note", label: "Nota debit" }]} />
        <Field label="Tarikh" name="adjustmentDate" type="date" defaultValue={todayIso()} required />
        <DocumentLinesEditor mode="amount" accounts={accounts} />
      </ActionForm>
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Nombor", "Jenis", "Tarikh", "Jumlah", "Baki", "Status", ""]}
          rows={rows.map((row) => [
            <Link key={row.id} href={`/app/purchases/adjustments/${row.id}`} className="underline">{row.adjustment_number ?? "Draf"}</Link>,
            row.adjustment_type,
            row.adjustment_date,
            displayMoney(row.total),
            displayMoney(row.outstanding_amount),
            <StatusBadge key={row.id} status={row.status} />,
            row.status === "draft" ? <InlineAction key={`${row.id}-p`} action={postAdjustmentAction} allowed={can("ap.adjustment.post")} id={row.id} label="Pos" /> : row.status === "posted" ? (
              <ActionForm key={`${row.id}-r`} action={reverseAdjustmentAction} allowed={can("ap.adjustment.reverse")} submitLabel="Songsang">
                <input type="hidden" name="id" value={row.id} />
                <Field label="Sebab" name="reason" required />
              </ActionForm>
            ) : "—",
          ])}
        />
      )}
    </div>
  );
}
