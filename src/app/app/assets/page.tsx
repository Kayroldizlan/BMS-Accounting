import { createAssetAction, depreciateAssetAction, postAssetAction } from "@/app/actions/ops";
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
import { companySelect } from "@/lib/workspace/query";

const METHODS = [{ value: "bank", label: "Bank" }, { value: "cash", label: "Tunai" }];

export default async function AssetsPage() {
  const { session, company, locale } = await requireWorkspace();
  const canWrite = hasPermission(session, "ops.asset.manage");
  const [rows, depreciations] = await Promise.all([
    companySelect<{ id: string; asset_code: string; name: string; acquired_on: string; cost: string; residual_value: string; accumulated_depreciation: string; status: string }>(
      "fixed_assets",
      "id, asset_code, name, acquired_on, cost, residual_value, accumulated_depreciation, status",
      company.id,
      { column: "asset_code", ascending: true },
    ),
    companySelect<{ id: string; asset_id: string; depreciation_date: string; amount: string; status: string }>(
      "asset_depreciations",
      "id, asset_id, depreciation_date, amount, status",
      company.id,
      { column: "depreciation_date" },
    ),
  ]);
  const codes = new Map(rows.map((row) => [row.id, row.asset_code]));
  const drafts = rows.filter((row) => row.status === "draft");
  const posted = rows.filter((row) => row.status === "posted");
  const option = (row: (typeof rows)[number]) => ({ value: row.id, label: `${row.asset_code} · ${row.name}` });

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "assets")} description="Pos aset mendebit aset tetap dan mengkredit tunai atau bank. Susut nilai mendebit belanja dan mengkredit susut nilai terkumpul." />
      {canWrite ? (
        <>
          <ActionForm action={createAssetAction} submitLabel={t(locale, "save")}>
            <Field label="Kod" name="code" required />
            <Field label="Nama" name="name" required />
            <Field label="Tarikh" name="acquiredOn" type="date" defaultValue={todayIso()} required />
            <Field label="Kos" name="cost" required />
            <Field label="Nilai sisa" name="residual" defaultValue="0" />
            <Field label="Hayat (bulan)" name="lifeMonths" defaultValue="60" />
            <SelectField label="Bayaran" name="method" options={METHODS} />
            <label className="flex items-center gap-2 text-sm"><input type="checkbox" name="post" value="1" /> Pos serta-merta</label>
          </ActionForm>
          {drafts.length > 0 ? (
            <ActionForm action={postAssetAction} submitLabel="Pos aset draf">
              <SelectField label="Aset draf" name="assetId" options={drafts.map(option)} required />
              <SelectField label="Bayaran" name="postMethod" options={METHODS} defaultValue="bank" required />
            </ActionForm>
          ) : null}
          {posted.length > 0 ? (
            <ActionForm action={depreciateAssetAction} submitLabel="Pos susut nilai">
              <SelectField label="Aset" name="depreciationAssetId" options={posted.map(option)} required />
              <Field label="Tarikh" name="depreciationDate" type="date" defaultValue={todayIso()} required />
              <Field label="Amaun" name="depreciationAmount" required />
            </ActionForm>
          ) : null}
        </>
      ) : null}
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Kod", "Nama", "Tarikh", "Kos", "Nilai sisa", "Susut nilai", "Status"]}
          rows={rows.map((row) => [
            row.asset_code,
            row.name,
            row.acquired_on,
            displayMoney(row.cost),
            displayMoney(row.residual_value),
            displayMoney(row.accumulated_depreciation),
            <StatusBadge key={row.id} status={row.status} />,
          ])}
        />
      )}
      {depreciations.length > 0 ? (
        <section className="space-y-3">
          <h2 className="text-base font-semibold">Susut nilai</h2>
          <RecordTable
            columns={["Aset", "Tarikh", "Amaun", "Status"]}
            rows={depreciations.map((row) => [
              codes.get(row.asset_id) ?? "—",
              row.depreciation_date,
              displayMoney(row.amount),
              <StatusBadge key={row.id} status={row.status} />,
            ])}
          />
        </section>
      ) : null}
      <CorrectionPanel
        session={session}
        companyId={company.id}
        records={[
          ...depreciations.map((row) => ({
            type: "asset_depreciation" as const,
            id: row.id,
            status: row.status,
            label: `Susut nilai ${codes.get(row.asset_id) ?? ""} · ${row.depreciation_date} · ${displayMoney(row.amount)}`,
          })),
          ...rows.map((row) => ({
            type: "fixed_asset" as const,
            id: row.id,
            status: row.status,
            label: `Aset ${row.asset_code} · ${row.name} · ${displayMoney(row.cost)}`,
          })),
        ]}
      />
    </div>
  );
}
