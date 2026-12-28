import Link from "next/link";

import { createCreditNoteAction, postCreditNoteAction } from "@/app/actions/ar";
import { ActionForm } from "@/components/workspace/action-form";
import { CorrectionPanel } from "@/components/workspace/correction-panel";
import { EmptyState } from "@/components/workspace/empty-state";
import { DocumentLinesEditor } from "@/components/workspace/document-lines-editor";
import { Field, SelectField } from "@/components/workspace/field";
import { InlineStateAction } from "@/components/workspace/inline-state-action";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { CREDITABLE_INVOICE_STATUSES, canCreditInvoice } from "@/lib/accounting/corrections";
import { formatMoney, parseMoney } from "@/lib/accounting/money";
import { t } from "@/lib/i18n/messages";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { displayMoney, todayIso } from "@/lib/workspace/format";
import { companySelect } from "@/lib/workspace/query";

export default async function CreditNotesPage({
  searchParams,
}: {
  searchParams: Promise<{ invoice?: string | string[] }>;
}) {
  const { session, company, locale } = await requireWorkspace();
  const { invoice: requested } = await searchParams;
  const canCreate = hasPermission(session, "ar.credit_note.create");
  const canPost = hasPermission(session, "ar.credit_note.post");
  const [notes, invoices, lines] = await Promise.all([
    companySelect<{ id: string; invoice_id: string; credit_note_number: string | null; credit_date: string; status: string; total: string; tax_total: string }>(
      "sales_credit_notes",
      "id, invoice_id, credit_note_number, credit_date, status, total, tax_total",
      company.id,
      { column: "credit_date" },
    ),
    companySelect<{ id: string; invoice_number: string | null; outstanding_amount: string; status: string }>(
      "sales_invoices",
      "id, invoice_number, outstanding_amount, status",
      company.id,
      { column: "invoice_date" },
      { column: "status", values: [...CREDITABLE_INVOICE_STATUSES, "credited"] },
    ),
    companySelect<{ credit_note_id: string; amount: string; tax_amount: string }>(
      "sales_credit_note_lines",
      "credit_note_id, amount, tax_amount",
      company.id,
    ),
  ]);
  const invoiceNumbers = new Map(invoices.map((invoice) => [invoice.id, invoice.invoice_number ?? invoice.id.slice(0, 8)]));
  const lineTotals = new Map<string, { total: bigint; tax: bigint }>();
  for (const line of lines) {
    const current = lineTotals.get(line.credit_note_id) ?? { total: 0n, tax: 0n };
    lineTotals.set(line.credit_note_id, {
      total: current.total + parseMoney(String(line.amount)),
      tax: current.tax + parseMoney(String(line.tax_amount)),
    });
  }
  const amounts = (row: (typeof notes)[number]) => {
    const draft = row.status === "draft" || row.status === "cancelled" ? lineTotals.get(row.id) : undefined;
    return draft
      ? { total: displayMoney(formatMoney(draft.total)), tax: displayMoney(formatMoney(draft.tax)) }
      : { total: displayMoney(row.total), tax: displayMoney(row.tax_total) };
  };
  const creditable = invoices.filter((invoice) => canCreditInvoice(invoice.status, invoice.outstanding_amount));
  const selected = typeof requested === "string" && creditable.some((invoice) => invoice.id === requested)
    ? requested
    : undefined;

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "creditNotes")} description="Nota kredit dipos melalui enjin jurnal sedia ada dan tidak boleh melebihi baki invois." />
      {canCreate ? (
        <>
          <ActionForm action={createCreditNoteAction} submitLabel={t(locale, "create")}>
            <SelectField
              label="Invois"
              name="invoiceId"
              defaultValue={selected}
              options={creditable.map((invoice) => ({
                value: invoice.id,
                label: `${invoice.invoice_number ?? invoice.id} · ${displayMoney(invoice.outstanding_amount)}`,
              }))}
              required
            />
            <Field label="Tarikh" name="noteDate" type="date" defaultValue={todayIso()} required />
            <DocumentLinesEditor mode="amount" withTax />
          </ActionForm>
        </>
      ) : null}
      {notes.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Nombor", "Invois", "Tarikh", "Jumlah", "Cukai", "Status", ""]}
          rows={notes.map((row) => [
            row.credit_note_number ?? "Draf",
            <Link key={`${row.id}-i`} href={`/app/sales/invoices/${row.invoice_id}`} className="underline">
              {invoiceNumbers.get(row.invoice_id) ?? "Invois"}
            </Link>,
            row.credit_date,
            amounts(row).total,
            amounts(row).tax,
            <StatusBadge key={row.id} status={row.status} />,
            row.status === "draft" && canPost ? <InlineStateAction key={`${row.id}-p`} action={postCreditNoteAction} id={row.id} label="Pos" /> : "—",
          ])}
        />
      )}
      <CorrectionPanel
        session={session}
        companyId={company.id}
        records={notes.map((row) => ({
          type: "sales_credit_note",
          id: row.id,
          status: row.status,
          label: `${row.credit_note_number ?? "Draf"} · ${invoiceNumbers.get(row.invoice_id) ?? "Invois"} · ${row.credit_date} · ${amounts(row).total}`,
        }))}
      />
    </div>
  );
}
