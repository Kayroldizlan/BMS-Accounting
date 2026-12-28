import Link from "next/link";

import { acceptQuotationAction, convertQuotationAction, createQuotationAction } from "@/app/actions/ar";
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
import { customerOptions } from "@/lib/workspace/lookups";
import { companySelect } from "@/lib/workspace/query";

export default async function QuotationsPage() {
  const { session, company, locale } = await requireWorkspace();
  const can = (permission: string) => hasPermission(session, permission);
  const [rows, customers] = await Promise.all([
    companySelect<{ id: string; quotation_number: string | null; quotation_date: string; status: string; total: string }>(
      "sales_quotations",
      "id, quotation_number, quotation_date, status, total",
      company.id,
      { column: "quotation_date" },
    ),
    customerOptions(company.id),
  ]);

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "quotations")} description="Sebut harga tidak mengepos jurnal." />
      <ActionForm action={createQuotationAction} allowed={can("ar.quotation.create")} submitLabel={t(locale, "create")}>
        <SelectField label="Pelanggan" name="customerId" options={customers} required />
        <Field label="Tarikh" name="quotationDate" type="date" defaultValue={todayIso()} required />
        <DocumentLinesEditor mode="quantityPrice" />
      </ActionForm>
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Nombor", "Tarikh", "Jumlah", "Status", ""]}
          rows={rows.map((row) => [
            <Link key={row.id} href={`/app/sales/quotations/${row.id}`} className="underline">
              {row.quotation_number ?? "Draf"}
            </Link>,
            row.quotation_date,
            displayMoney(row.total),
            <StatusBadge key={row.id} status={row.status} />,
            row.status === "draft" || row.status === "sent" ? (
              <InlineAction key={`${row.id}-a`} action={acceptQuotationAction} allowed={can("ar.quotation.approve")} id={row.id} label="Terima" />
            ) : row.status === "accepted" ? (
              <InlineAction key={`${row.id}-c`} action={convertQuotationAction} allowed={can("ar.quotation.approve")} id={row.id} label="Tukar kepada pesanan" />
            ) : "—",
          ])}
        />
      )}
    </div>
  );
}
