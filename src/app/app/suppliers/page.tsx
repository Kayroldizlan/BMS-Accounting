import { createSupplierAction } from "@/app/actions/ap";
import { ActionForm } from "@/components/workspace/action-form";
import { EmptyState } from "@/components/workspace/empty-state";
import { Field } from "@/components/workspace/field";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { t } from "@/lib/i18n/messages";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { companySelect } from "@/lib/workspace/query";

export default async function SuppliersPage() {
  const { session, company, locale } = await requireWorkspace();
  const can = (permission: string) => hasPermission(session, permission);
  const rows = await companySelect<{ id: string; supplier_code: string; registered_name: string; status: string }>(
    "suppliers",
    "id, supplier_code, registered_name, status",
    company.id,
    { column: "supplier_code", ascending: true },
  );

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "suppliers")} description="Induk pembekal syarikat aktif." />
      <ActionForm action={createSupplierAction} allowed={can("ap.supplier.create")} submitLabel={t(locale, "create")}>
        <Field label="Kod" name="code" required />
        <Field label="Nama berdaftar" name="name" required />
        <Field label="TIN" name="tin" />
        <Field label="Telefon" name="phone" />
      </ActionForm>
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Kod", "Nama", "Status"]}
          rows={rows.map((row) => [row.supplier_code, row.registered_name, <StatusBadge key={row.id} status={row.status} />])}
        />
      )}
    </div>
  );
}
