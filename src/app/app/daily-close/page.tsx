import { dailyCloseAction } from "@/app/actions/ops";
import { ActionForm } from "@/components/workspace/action-form";
import { CorrectionPanel } from "@/components/workspace/correction-panel";
import { EmptyState } from "@/components/workspace/empty-state";
import { Field } from "@/components/workspace/field";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { t } from "@/lib/i18n/messages";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { displayMoney, todayIso } from "@/lib/workspace/format";
import { companySelect } from "@/lib/workspace/query";

export default async function DailyClosePage() {
  const { session, company, locale } = await requireWorkspace();
  const rows = await companySelect<{ id: string; closing_date: string; counted_cash: string; book_cash: string; variance: string; status: string }>(
    "daily_closings",
    "id, closing_date, counted_cash, book_cash, variance, status",
    company.id,
    { column: "closing_date" },
  );

  return (
    <div className="space-y-6">
      <PageHeader
        title={t(locale, "dailyClose")}
        description="Baki buku diambil daripada jurnal tunai yang telah dipos. Selisih mengepos pendapatan lain atau belanja."
      />
      {hasPermission(session, "ops.daily_close") ? (
        <ActionForm action={dailyCloseAction} submitLabel={t(locale, "save")}>
          <Field label="Tarikh" name="date" type="date" defaultValue={todayIso()} required />
          <Field label="Tunai dikira" name="counted" required />
          <Field label="Catatan" name="notes" />
        </ActionForm>
      ) : null}
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Tarikh", "Dikira", "Buku", "Selisih", "Status"]}
          rows={rows.map((row) => [
            row.closing_date,
            displayMoney(row.counted_cash),
            displayMoney(row.book_cash),
            displayMoney(row.variance),
            <StatusBadge key={row.id} status={row.status} />,
          ])}
        />
      )}
      <CorrectionPanel
        session={session}
        companyId={company.id}
        records={rows.map((row) => ({
          type: "daily_closing",
          id: row.id,
          status: row.status,
          label: `${row.closing_date} · selisih ${displayMoney(row.variance)}`,
        }))}
      />
    </div>
  );
}
