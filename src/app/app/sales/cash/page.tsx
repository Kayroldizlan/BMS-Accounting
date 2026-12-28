import { createCashSaleAction } from "@/app/actions/ops";
import { ActionForm } from "@/components/workspace/action-form";
import { CorrectionPanel } from "@/components/workspace/correction-panel";
import { EmptyState } from "@/components/workspace/empty-state";
import { Field, SelectField } from "@/components/workspace/field";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { t } from "@/lib/i18n/messages";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { displayMoney, todayIso } from "@/lib/workspace/format";
import { productOptions } from "@/lib/workspace/lookups";
import { companySelect } from "@/lib/workspace/query";

export default async function CashSalesPage() {
  const { session, company, locale } = await requireWorkspace();
  const canWrite = hasPermission(session, "ops.cash_sale.post");
  const [rows, products] = await Promise.all([
    companySelect<{ id: string; sale_number: string | null; sale_date: string; amount: string; status: string; description: string }>(
      "cash_sales",
      "id, sale_number, sale_date, amount, status, description",
      company.id,
      { column: "sale_date" },
    ),
    productOptions(company.id, true),
  ]);

  return (
    <div className="space-y-6">
      <PageHeader
        title={t(locale, "cashSales")}
        description="Andaian: jualan tunai mengepos debit tunai atau bank dan kredit hasil. Ia tidak mencipta penghutang."
      />
      {canWrite ? (
        <>
          <ActionForm action={createCashSaleAction} submitLabel={t(locale, "post")}>
            <Field label="Tarikh" name="date" type="date" defaultValue={todayIso()} required />
            <SelectField label="Kaedah" name="method" options={[{ value: "cash", label: "Tunai" }, { value: "bank", label: "Bank" }]} defaultValue="cash" />
            <Field label="Keterangan" name="description" required />
            <Field label="Amaun" name="amount" required />
            <SelectField label="Produk stok (pilihan)" name="productId" options={products} />
            <Field label="Kuantiti stok" name="quantity" />
          </ActionForm>
        </>
      ) : null}
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Nombor", "Tarikh", "Keterangan", "Amaun", "Status"]}
          rows={rows.map((row) => [row.sale_number ?? "Draf", row.sale_date, row.description, displayMoney(row.amount), <StatusBadge key={row.id} status={row.status} />])}
        />
      )}
      <CorrectionPanel session={session} companyId={company.id} records={rows.map((row) => ({ type: "cash_sale", id: row.id, status: row.status, label: `${row.sale_number ?? "Draf"} · ${row.sale_date} · ${row.description} · ${displayMoney(row.amount)}` }))} />
    </div>
  );
}
