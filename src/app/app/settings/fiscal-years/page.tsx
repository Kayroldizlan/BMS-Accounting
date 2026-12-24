import { createFiscalYearAction } from "@/app/actions/accounting";
import { ActionForm } from "@/components/workspace/action-form";
import { EmptyState } from "@/components/workspace/empty-state";
import { Field } from "@/components/workspace/field";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";
import { companySelect } from "@/lib/workspace/query";

export default async function FiscalYearsPage() {
  const { company, locale } = await requireWorkspace();
  const rows = await companySelect<{ id: string; label: string; starts_on: string; ends_on: string; status: string }>(
    "fiscal_years",
    "id, label, starts_on, ends_on, status",
    company.id,
    { column: "starts_on" },
  );

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "fiscalYears")} description="Tahun kewangan ialah 1 April hingga 31 Mac." />
      <ActionForm action={createFiscalYearAction} submitLabel={t(locale, "setupYear")}>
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
    </div>
  );
}
