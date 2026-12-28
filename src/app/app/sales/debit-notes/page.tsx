import { createDebitNoteAction, postDebitNoteAction } from "@/app/actions/ar";
import { ActionForm } from "@/components/workspace/action-form";
import { EmptyState } from "@/components/workspace/empty-state";
import { DocumentLinesEditor } from "@/components/workspace/document-lines-editor";
import { Field, SelectField } from "@/components/workspace/field";
import { InlineAction } from "@/components/workspace/inline-action";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { t } from "@/lib/i18n/messages";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { displayMoney, todayIso } from "@/lib/workspace/format";
import { customerOptions } from "@/lib/workspace/lookups";
import { companySelect } from "@/lib/workspace/query";

export default async function DebitNotesPage() {
  const { session, company, locale } = await requireWorkspace();
  const can = (permission: string) => hasPermission(session, permission);
  const [notes, customers] = await Promise.all([
    companySelect<{ id: string; debit_note_number: string | null; debit_date: string; status: string; total: string }>(
      "sales_debit_notes",
      "id, debit_note_number, debit_date, status, total",
      company.id,
      { column: "debit_date" },
    ),
    customerOptions(company.id),
  ]);

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "debitNotes")} description="Nota debit menambah baki penghutang selepas dipos." />
      <ActionForm action={createDebitNoteAction} allowed={can("ar.debit_note.create")} submitLabel={t(locale, "create")}>
        <SelectField label="Pelanggan" name="customerId" options={customers} required />
        <Field label="Tarikh" name="noteDate" type="date" defaultValue={todayIso()} required />
        <DocumentLinesEditor mode="amount" withTax />
      </ActionForm>
      {notes.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Nombor", "Tarikh", "Jumlah", "Status", ""]}
          rows={notes.map((row) => [
            row.debit_note_number ?? "Draf",
            row.debit_date,
            displayMoney(row.total),
            <StatusBadge key={row.id} status={row.status} />,
            row.status === "draft" ? <InlineAction key={`${row.id}-p`} action={postDebitNoteAction} allowed={can("ar.debit_note.post")} id={row.id} label="Pos" /> : "—",
          ])}
        />
      )}
    </div>
  );
}
