import { postOpeningBalanceAction } from "@/app/actions/accounting";
import { ActionForm } from "@/components/workspace/action-form";
import { Denied } from "@/components/workspace/denied";
import { EmptyState } from "@/components/workspace/empty-state";
import { Field, SelectField } from "@/components/workspace/field";
import { JournalLinesEditor } from "@/components/workspace/journal-lines-editor";
import { PageHeader } from "@/components/workspace/page-header";
import { t } from "@/lib/i18n/messages";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { accountOptions } from "@/lib/workspace/lookups";
import { companySelect } from "@/lib/workspace/query";

export default async function OpeningBalancesPage() {
  const { session, company, locale } = await requireWorkspace();
  if (!session.demo && !hasPermission(session, "opening_balance.post")) {
    return <Denied message={t(locale, "permissionDenied")} />;
  }

  const [accounts, years] = await Promise.all([
    accountOptions(company.id),
    companySelect<{ id: string; label: string; starts_on: string }>("fiscal_years", "id, label, starts_on", company.id, {
      column: "starts_on",
    }),
  ]);

  return (
    <div className="space-y-6">
      <PageHeader
        title={t(locale, "openingBalances")}
        description="Baki awal dipos sebagai jurnal seimbang. Pembetulan dibuat dengan songsangan, bukan dengan mengubah jurnal yang telah dipos."
      />
      {accounts.length < 2 || years.length === 0 ? (
        <EmptyState
          title={t(locale, "emptyTitle")}
          body={years.length === 0 ? t(locale, "onboardingYear") : t(locale, "onboardingChart")}
        />
      ) : (
        <ActionForm action={postOpeningBalanceAction} submitLabel="Pos baki awal">
          <SelectField
            label="Tahun kewangan"
            name="fiscalYearId"
            options={years.map((year) => ({ value: year.id, label: year.label }))}
            required
          />
          <Field label="Tarikh" name="journalDate" type="date" defaultValue={years[0]?.starts_on} required />
          <JournalLinesEditor accounts={accounts} />
        </ActionForm>
      )}
    </div>
  );
}
