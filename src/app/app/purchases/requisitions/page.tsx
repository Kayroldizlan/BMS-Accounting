import Link from "next/link";

import { approveRequisitionAction, createRequisitionAction, submitRequisitionAction } from "@/app/actions/ap";
import { ActionForm } from "@/components/workspace/action-form";
import { EmptyState } from "@/components/workspace/empty-state";
import { DocumentLinesEditor } from "@/components/workspace/document-lines-editor";
import { Field } from "@/components/workspace/field";
import { InlineAction } from "@/components/workspace/inline-action";
import { PageHeader } from "@/components/workspace/page-header";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import { t } from "@/lib/i18n/messages";
import { hasPermission, requireWorkspace } from "@/lib/workspace/access";
import { todayIso } from "@/lib/workspace/format";
import { companySelect } from "@/lib/workspace/query";

export default async function RequisitionsPage() {
  const { session, company, locale } = await requireWorkspace();
  const can = (permission: string) => hasPermission(session, permission);
  const rows = await companySelect<{ id: string; requisition_number: string | null; requested_date: string; status: string; description: string | null }>(
    "purchase_requisitions",
    "id, requisition_number, requested_date, status, description",
    company.id,
    { column: "requested_date" },
  );

  return (
    <div className="space-y-6">
      <PageHeader title={t(locale, "requisitions")} description="Permintaan belian tidak mengepos jurnal." />
      <ActionForm action={createRequisitionAction} allowed={can("ap.requisition.create")} submitLabel={t(locale, "create")}>
        <Field label="Tarikh" name="requestedDate" type="date" defaultValue={todayIso()} required />
        <Field label="Keterangan permintaan" name="requestDescription" />
        <DocumentLinesEditor mode="requisition" />
      </ActionForm>
      {rows.length === 0 ? (
        <EmptyState title={t(locale, "emptyTitle")} body={t(locale, "emptyBody")} />
      ) : (
        <RecordTable
          columns={["Nombor", "Tarikh", "Status", ""]}
          rows={rows.map((row) => [
            <Link key={row.id} href={`/app/purchases/requisitions/${row.id}`} className="underline">{row.requisition_number ?? "Draf"}</Link>,
            row.requested_date,
            <StatusBadge key={row.id} status={row.status} />,
            <div key={`${row.id}-a`} className="flex gap-2">
              {row.status === "draft" ? <InlineAction action={submitRequisitionAction} allowed={can("ap.requisition.submit")} id={row.id} label="Hantar" /> : null}
              {row.status === "submitted" || row.status === "pending_approval" ? <InlineAction action={approveRequisitionAction} allowed={can("ap.requisition.approve")} id={row.id} label="Lulus" /> : null}
            </div>,
          ])}
        />
      )}
    </div>
  );
}
