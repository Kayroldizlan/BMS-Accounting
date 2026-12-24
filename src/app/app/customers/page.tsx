import { createCustomerAction } from "@/app/actions/ar";
import { ActionForm } from "@/components/workspace/action-form";
import { EmptyState } from "@/components/workspace/empty-state";
import { Field } from "@/components/workspace/field";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { Denied } from "@/components/workspace/denied";
import { t } from "@/lib/i18n/messages";
import { hasPermission, permissionMessage, requireWorkspace } from "@/lib/workspace/access";
import { companySelect } from "@/lib/workspace/query";

export default async function CustomersPage() {
  const { session, company, locale } = await requireWorkspace();
  if (!hasPermission(session, "ar.customer.read")) return <Denied message={await permissionMessage()} />;
  const rows = await companySelect<{ id: string; customer_code: string; name: string; status: string; tin: string | null }>(
    "customers",
    "id, customer_code, name, status, tin",
    company.id,
    { column: "customer_code", ascending: true },
  );

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "customers")} description="Induk pelanggan syarikat aktif." />
      {hasPermission(session, "ar.customer.create") ? (
        <ActionForm action={createCustomerAction} submitLabel={t(locale, "create")}>
          <div className="grid gap-3 md:grid-cols-2">
            <Field label="Kod" name="code" required />
            <Field label="Nama" name="name" required />
            <Field label="TIN" name="tin" />
            <Field label="Telefon" name="phone" />
            <Field label="E-mel" name="email" type="email" />
          </div>
        </ActionForm>
      ) : null}
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Kod", "Nama", "TIN", t(locale, "status")]}
          rows={rows.map((row) => [row.customer_code, row.name, row.tin ?? "—", <StatusBadge key={row.id} status={row.status} />])}
        />
      )}
    </div>
  );
}
