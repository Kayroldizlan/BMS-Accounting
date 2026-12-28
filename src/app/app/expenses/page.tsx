import { createExpenseAction, postExpenseAction } from "@/app/actions/ops";
import { ActionForm } from "@/components/workspace/action-form";
import { CorrectionPanel } from "@/components/workspace/correction-panel";
import { EmptyState } from "@/components/workspace/empty-state";
import { Field, SelectField } from "@/components/workspace/field";
import { InlineStateAction } from "@/components/workspace/inline-state-action";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { t } from "@/lib/i18n/messages";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { displayMoney, todayIso } from "@/lib/workspace/format";
import { accountOptions } from "@/lib/workspace/lookups";
import { companySelect } from "@/lib/workspace/query";

export default async function ExpensesPage() {
  const { session, company, locale } = await requireWorkspace();
  const canWrite = hasPermission(session, "ops.expense.create");
  const canPost = hasPermission(session, "ops.expense.post");
  const [rows, accounts] = await Promise.all([
    companySelect<{ id: string; expense_number: string | null; expense_date: string; payee: string; amount: string; status: string; document_kind: string }>(
      "expenses",
      "id, expense_number, expense_date, payee, amount, status, document_kind",
      company.id,
      { column: "expense_date" },
    ),
    accountOptions(company.id, ["operating_expense", "other_expense", "cost_of_sales"]),
  ]);
  const expenses = rows.filter((row) => row.document_kind === "expense");

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "expenses")} description="Pos perbelanjaan mendebit akaun belanja dan mengkredit tunai atau bank." />
      {canWrite ? (
        <>
          <ActionForm action={createExpenseAction} submitLabel={t(locale, "save")}>
            <input type="hidden" name="documentKind" value="expense" />
            <Field label="Tarikh" name="date" type="date" defaultValue={todayIso()} required />
            <Field label="Penerima" name="payee" required />
            <Field label="Keterangan" name="description" required />
            <Field label="Amaun" name="amount" required />
            <SelectField label="Kaedah" name="method" options={[{ value: "cash", label: "Tunai" }, { value: "bank", label: "Bank" }]} />
            <SelectField label="Akaun belanja" name="expenseAccountId" options={accounts} required />
            {canPost ? <label className="flex items-center gap-2 text-sm"><input type="checkbox" name="post" value="1" /> Pos serta-merta</label> : null}
          </ActionForm>
        </>
      ) : null}
      {expenses.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Nombor", "Tarikh", "Penerima", "Amaun", "Status", ""]}
          rows={expenses.map((row) => [
            row.expense_number ?? "Draf",
            row.expense_date,
            row.payee,
            displayMoney(row.amount),
            <StatusBadge key={row.id} status={row.status} />,
            row.status === "draft" && canPost ? <InlineStateAction key={`${row.id}-p`} action={postExpenseAction} id={row.id} label="Pos" /> : "—",
          ])}
        />
      )}
      <CorrectionPanel session={session} companyId={company.id} records={expenses.map((row) => ({ type: "expense", id: row.id, status: row.status, label: `${row.expense_number ?? "Draf"} · ${row.expense_date} · ${row.payee} · ${displayMoney(row.amount)}` }))} />
    </div>
  );
}
