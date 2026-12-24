import { createAssetAction, depreciateAssetAction } from "@/app/actions/ops";
import { ActionForm } from "@/components/workspace/action-form";
import { EmptyState } from "@/components/workspace/empty-state";
import { Field, SelectField } from "@/components/workspace/field";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";
import { displayMoney, todayIso } from "@/lib/workspace/format";
import { companySelect } from "@/lib/workspace/query";

export default async function AssetsPage() {
  const { company, locale } = await requireWorkspace();
  const rows = await companySelect<{ id: string; asset_code: string; name: string; cost: string; accumulated_depreciation: string; status: string }>(
    "fixed_assets",
    "id, asset_code, name, cost, accumulated_depreciation, status",
    company.id,
    { column: "asset_code", ascending: true },
  );

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "assets")} description="Pos aset mendebit aset tetap dan mengkredit tunai atau bank. Susut nilai mendebit belanja dan mengkredit susut nilai terkumpul." />
      <ActionForm action={createAssetAction} submitLabel={t(locale, "save")}>
        <Field label="Kod" name="code" required />
        <Field label="Nama" name="name" required />
        <Field label="Tarikh" name="acquiredOn" type="date" defaultValue={todayIso()} required />
        <Field label="Kos" name="cost" required />
        <Field label="Nilai sisa" name="residual" defaultValue="0" />
        <Field label="Hayat (bulan)" name="lifeMonths" defaultValue="60" />
        <SelectField label="Bayaran" name="method" options={[{ value: "bank", label: "Bank" }, { value: "cash", label: "Tunai" }]} />
        <label className="flex items-center gap-2 text-sm"><input type="checkbox" name="post" value="1" /> Pos serta-merta</label>
      </ActionForm>
      <ActionForm action={depreciateAssetAction} submitLabel="Pos susut nilai">
        <SelectField label="Aset" name="id" options={rows.filter((row) => row.status === "posted").map((row) => ({ value: row.id, label: `${row.asset_code} · ${row.name}` }))} required />
        <Field label="Tarikh" name="date" type="date" defaultValue={todayIso()} required />
        <Field label="Amaun" name="amount" required />
      </ActionForm>
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Kod", "Nama", "Kos", "Susut nilai", "Status"]}
          rows={rows.map((row) => [row.asset_code, row.name, displayMoney(row.cost), displayMoney(row.accumulated_depreciation), <StatusBadge key={row.id} status={row.status} />])}
        />
      )}
    </div>
  );
}
