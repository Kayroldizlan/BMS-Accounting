import Link from "next/link";

import { cancelInvoiceAction, postInvoiceAction } from "@/app/actions/ar";
import { EmptyState } from "@/components/workspace/empty-state";
import { InlineAction } from "@/components/workspace/inline-action";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";
import { displayMoney } from "@/lib/workspace/format";
import { companySelect } from "@/lib/workspace/query";

export default async function InvoicesPage() {
  const { company, locale } = await requireWorkspace();
  const rows = await companySelect<{
    id: string;
    invoice_number: string | null;
    invoice_date: string;
    status: string;
    total: string;
    outstanding_amount: string;
  }>("sales_invoices", "id, invoice_number, invoice_date, status, total, outstanding_amount", company.id, {
    column: "invoice_date",
  });

  return (
    <div className="space-y-6">
      <PageHeader
        title={t(locale, "invoices")}
        description="Invois draf tidak menjejaskan lejar. Pos mencipta jurnal seimbang."
        actionHref="/app/sales/invoices/new"
        actionLabel={t(locale, "create")}
      />
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Nombor", "Tarikh", "Jumlah", "Baki", "Status", ""]}
          rows={rows.map((row) => [
            <Link key={row.id} href={`/app/sales/invoices/${row.id}`} className="underline">
              {row.invoice_number ?? "Draf"}
            </Link>,
            row.invoice_date,
            displayMoney(row.total),
            displayMoney(row.outstanding_amount),
            <StatusBadge key={`${row.id}-s`} status={row.status} />,
            row.status === "draft" || row.status === "approved" ? (
              <div key={`${row.id}-a`} className="flex gap-2">
                {row.status === "draft" ? <InlineAction action={postInvoiceAction} id={row.id} label="Pos" /> : null}
                <InlineAction action={cancelInvoiceAction} id={row.id} label="Batal" />
              </div>
            ) : "Nota kredit",
          ])}
        />
      )}
    </div>
  );
}
