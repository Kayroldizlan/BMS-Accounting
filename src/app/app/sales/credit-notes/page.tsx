import { createCreditNoteAction, postCreditNoteAction } from "@/app/actions/ar";
import { ActionForm } from "@/components/workspace/action-form";
import { EmptyState } from "@/components/workspace/empty-state";
import { DocumentLinesEditor } from "@/components/workspace/document-lines-editor";
import { Field, SelectField } from "@/components/workspace/field";
import { InlineAction } from "@/components/workspace/inline-action";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { t } from "@/lib/i18n/messages";
import { requireWorkspace } from "@/lib/workspace/access";
import { displayMoney, todayIso } from "@/lib/workspace/format";
import { companySelect } from "@/lib/workspace/query";

export default async function CreditNotesPage() {
  const { company, locale } = await requireWorkspace();
  const [notes, invoices] = await Promise.all([
    companySelect<{ id: string; credit_note_number: string | null; credit_date: string; status: string; total: string }>(
      "sales_credit_notes",
      "id, credit_note_number, credit_date, status, total",
      company.id,
      { column: "credit_date" },
    ),
    companySelect<{ id: string; invoice_number: string | null }>(
      "sales_invoices",
      "id, invoice_number",
      company.id,
      { column: "invoice_date" },
    ),
  ]);

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "creditNotes")} description="Nota kredit dipos melalui enjin jurnal sedia ada." />
      <ActionForm action={createCreditNoteAction} submitLabel={t(locale, "create")}>
        <SelectField
          label="Invois"
          name="invoiceId"
          options={invoices.map((invoice) => ({ value: invoice.id, label: invoice.invoice_number ?? invoice.id }))}
          required
        />
        <Field label="Tarikh" name="noteDate" type="date" defaultValue={todayIso()} required />
        <DocumentLinesEditor mode="amount" />
      </ActionForm>
      {notes.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Nombor", "Tarikh", "Jumlah", "Status", ""]}
          rows={notes.map((row) => [
            row.credit_note_number ?? "Draf",
            row.credit_date,
            displayMoney(row.total),
            <StatusBadge key={row.id} status={row.status} />,
            row.status === "draft" ? <InlineAction key={`${row.id}-p`} action={postCreditNoteAction} id={row.id} label="Pos" /> : "—",
          ])}
        />
      )}
    </div>
  );
}
