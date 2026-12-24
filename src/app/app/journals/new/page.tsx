import { createJournalAction } from "@/app/actions/accounting";
import { ActionForm } from "@/components/workspace/action-form";
import { Denied } from "@/components/workspace/denied";
import { EmptyState } from "@/components/workspace/empty-state";
import { Field } from "@/components/workspace/field";
import { JournalLinesEditor } from "@/components/workspace/journal-lines-editor";
import { PageHeader } from "@/components/workspace/page-header";
import { t } from "@/lib/i18n/messages";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { todayIso } from "@/lib/workspace/format";
import { accountOptions } from "@/lib/workspace/lookups";

export default async function NewJournalPage() {
  const { session, company, locale } = await requireWorkspace();
  if (!session.demo && !hasPermission(session, "journal.draft")) {
    return <Denied message={t(locale, "permissionDenied")} />;
  }
  const accounts = await accountOptions(company.id);

  return (
    <div className="space-y-6">
      <PageHeader
        title={t(locale, "journals")}
        description="Simpan draf jurnal manual. Setiap baris hanya debit atau kredit, dan jumlah mesti seimbang."
      />
      {accounts.length < 2 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "onboardingChart")} />
      ) : (
        <ActionForm action={createJournalAction} submitLabel={t(locale, "save")}>
          <Field label="Tarikh jurnal" name="journalDate" type="date" defaultValue={todayIso()} required />
          <Field label="Keterangan" name="description" required />
          <JournalLinesEditor accounts={accounts} />
        </ActionForm>
      )}
    </div>
  );
}
