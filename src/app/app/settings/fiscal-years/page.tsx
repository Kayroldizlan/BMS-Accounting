import {
  closePeriodAction,
  createFiscalYearAction,
  lockPeriodAction,
  reopenPeriodAction,
  unlockPeriodAction,
} from "@/app/actions/accounting";
import { ActionForm } from "@/components/workspace/action-form";
import { EmptyState } from "@/components/workspace/empty-state";
import { Field } from "@/components/workspace/field";
import { InlineAction } from "@/components/workspace/inline-action";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { t } from "@/lib/i18n/messages";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { companySelect } from "@/lib/workspace/query";

export default async function FiscalYearsPage() {
  const { session, company, locale } = await requireWorkspace();
  const [rows, periods] = await Promise.all([
    companySelect<{ id: string; label: string; starts_on: string; ends_on: string; status: string }>(
      "fiscal_years",
      "id, label, starts_on, ends_on, status",
      company.id,
      { column: "starts_on" },
    ),
    companySelect<{
      id: string;
      period_number: number;
      starts_on: string;
      ends_on: string;
      status: string;
      fiscal_year_id: string;
    }>("fiscal_periods", "id, period_number, starts_on, ends_on, status, fiscal_year_id", company.id, {
      column: "starts_on",
      ascending: true,
    }),
  ]);
  const yearLabel = new Map(rows.map((row) => [row.id, row.label]));

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "fiscalYears")} description="Tahun kewangan ialah 1 April hingga 31 Mac. Tempoh dikunci atau ditutup selepas semakan." />
      <ActionForm action={createFiscalYearAction} allowed={hasPermission(session, "period.lock")} submitLabel={t(locale, "setupYear")}>
        <Field label="Tahun mula" name="startYear" defaultValue="2026" required />
      </ActionForm>
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "onboardingYear")} />
      ) : (
        <RecordTable
          columns={["Label", "Mula", "Tamat", "Status"]}
          rows={rows.map((row) => [row.label, row.starts_on, row.ends_on, row.status])}
        />
      )}
      {periods.length > 0 ? (
        <RecordTable
          columns={["Tahun", "Tempoh", "Mula", "Tamat", "Status", "Tindakan"]}
          rows={periods.map((period) => [
            yearLabel.get(period.fiscal_year_id) ?? period.fiscal_year_id,
            String(period.period_number),
            period.starts_on,
            period.ends_on,
            <StatusBadge key={`${period.id}-status`} status={period.status} />,
            <div key={`${period.id}-actions`} className="flex flex-wrap gap-2">
              {period.status === "open" && hasPermission(session, "period.lock") ? (
                <InlineAction action={lockPeriodAction} id={period.id} label="Kunci" />
              ) : null}
              {period.status === "locked" && hasPermission(session, "period.lock") ? (
                <InlineAction action={unlockPeriodAction} id={period.id} label="Buka kunci" />
              ) : null}
              {period.status !== "closed" && hasPermission(session, "period.close") ? (
                <InlineAction action={closePeriodAction} id={period.id} label="Tutup" />
              ) : null}
              {period.status === "closed" && hasPermission(session, "period.reopen") ? (
                <InlineAction action={reopenPeriodAction} id={period.id} label="Buka semula" />
              ) : null}
            </div>,
          ])}
        />
      ) : null}
    </div>
  );
}
