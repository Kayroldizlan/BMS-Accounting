import Link from "next/link";

import { EmptyState } from "@/components/workspace/empty-state";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";
import { companySelect } from "@/lib/workspace/query";

export default async function DocumentsPage() {
  const { company, locale } = await requireWorkspace();
  const [invoices, bills, journals] = await Promise.all([
    companySelect<{ id: string; invoice_number: string | null; status: string }>("sales_invoices", "id, invoice_number, status", company.id, { column: "invoice_date" }),
    companySelect<{ id: string; bill_number: string | null; status: string }>("supplier_bills", "id, bill_number, status", company.id, { column: "created_at" }),
    companySelect<{ id: string; journal_number: string | null; journal_date: string; status: string; source_type: string }>(
      "journal_entries",
      "id, journal_number, journal_date, status, source_type",
      company.id,
      { column: "journal_date" },
    ),
  ]);

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "documents")} description="Senarai dokumen dan jurnal syarikat aktif." />
      <div className="flex flex-wrap gap-2 text-sm">
        <Link className="underline" href="/app/sales/invoices/new">Invois baharu</Link>
        <Link className="underline" href="/app/sales/quotations">Sebut harga</Link>
        <Link className="underline" href="/app/receipts">Resit</Link>
        <Link className="underline" href="/app/purchases/orders">Pesanan belian</Link>
      </div>
      {journals.length + invoices.length + bills.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Jenis", "Nombor", "Tarikh", "Status"]}
          rows={[
            ...invoices.map((row) => ["Invois", row.invoice_number ?? "Draf", "—", <StatusBadge key={row.id} status={row.status} />]),
            ...bills.map((row) => ["Bil", row.bill_number ?? "Draf", "—", <StatusBadge key={row.id} status={row.status} />]),
            ...journals.map((row) => [row.source_type, row.journal_number ?? "Draf", row.journal_date, <StatusBadge key={row.id} status={row.status} />]),
          ]}
        />
      )}
    </div>
  );
}
