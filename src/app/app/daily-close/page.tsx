import { dailyCloseAction } from "@/app/actions/ops";
import { ActionForm } from "@/components/workspace/action-form";
import { EmptyState } from "@/components/workspace/empty-state";
import { Field } from "@/components/workspace/field";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";
import { displayMoney, todayIso } from "@/lib/workspace/format";
import { companySelect } from "@/lib/workspace/query";

export default async function DailyClosePage() {
  const { company, locale } = await requireWorkspace();
  const rows = await companySelect<{ id: string; closing_date: string; counted_cash: string; book_cash: string; variance: string }>(
    "daily_closings",
    "id, closing_date, counted_cash, book_cash, variance",
    company.id,
    { column: "closing_date" },
  );

  return (
    <div className="space-y-6">
      <PageHeader
        title={t(locale, "dailyClose")}
        description="Baki buku diambil daripada jurnal tunai yang telah dipos. Selisih mengepos pendapatan lain atau belanja."
      />
      <ActionForm action={dailyCloseAction} submitLabel={t(locale, "save")}>
        <Field label="Tarikh" name="date" type="date" defaultValue={todayIso()} required />
        <Field label="Tunai dikira" name="counted" required />
        <Field label="Catatan" name="notes" />
      </ActionForm>
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Tarikh", "Dikira", "Buku", "Selisih"]}
          rows={rows.map((row) => [row.closing_date, displayMoney(row.counted_cash), displayMoney(row.book_cash), displayMoney(row.variance)])}
        />
      )}
    </div>
  );
}
