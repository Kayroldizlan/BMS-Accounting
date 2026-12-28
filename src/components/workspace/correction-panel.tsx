import Link from "next/link";

import { correctDocumentAction } from "@/app/actions/corrections";
import { ActionForm } from "@/components/workspace/action-form";
import { Field, SelectField } from "@/components/workspace/field";
import { RecordTable } from "@/components/workspace/record-table";
import {
  CORRECTION_RULES,
  correctionActionFor,
  correctionTarget,
  type CorrectableDocument,
} from "@/lib/accounting/corrections";
import type { SessionContext } from "@/lib/auth/session";
import { createReadClient } from "@/lib/supabase/read";
import { hasPermission } from "@/lib/workspace/access";
import { todayIso } from "@/lib/workspace/format";
import { companySelect } from "@/lib/workspace/query";

export type CorrectionRecord = {
  type: CorrectableDocument;
  id: string;
  status: string;
  label: string;
  blocked?: boolean;
};

type CorrectionRow = {
  id: string;
  document_type: CorrectableDocument;
  document_id: string;
  action: "cancel" | "reverse";
  reason: string;
  effective_date: string;
  reversal_journal_id: string | null;
  created_by: string;
  created_at: string;
};

export async function CorrectionPanel({
  session,
  companyId,
  records,
}: {
  session: SessionContext;
  companyId: string;
  records: CorrectionRecord[];
}) {
  if (records.length === 0) return null;
  const can = (permission: string) => hasPermission(session, permission);
  const types = [...new Set(records.map((record) => record.type))];
  const labels = new Map(records.map((record) => [`${record.type}:${record.id}`, record.label]));

  const options = records.flatMap((record) => {
    const action = record.blocked ? null : correctionActionFor(record.type, record.status, can);
    if (!action) return [];
    return [{
      value: correctionTarget(record.type, record.id, action),
      label: `${action === "cancel" ? "Batal draf" : "Songsang"} · ${record.label}`,
    }];
  });

  const corrected = records.some((record) => record.status === "cancelled" || record.status === "reversed");
  const history = corrected
    ? (await companySelect<CorrectionRow>(
        "document_corrections",
        "id, document_type, document_id, action, reason, effective_date, reversal_journal_id, created_by, created_at",
        companyId,
        { column: "created_at" },
        { column: "document_type", values: types },
      )).filter((row) => labels.has(`${row.document_type}:${row.document_id}`))
    : [];

  const users = new Map<string, string>();
  if (history.length > 0) {
    const supabase = await createReadClient();
    const { data } = await supabase
      .from("profiles")
      .select("id, full_name")
      .in("id", [...new Set(history.map((row) => row.created_by))]);
    for (const profile of data ?? []) users.set(profile.id, profile.full_name || profile.id.slice(0, 8));
  }
  const canReadJournal = can("journal.read");

  if (options.length === 0 && history.length === 0) return null;

  return (
    <section className="space-y-4" aria-labelledby="correction-heading">
      <h2 id="correction-heading" className="text-base font-semibold">Pembetulan</h2>
      {options.length > 0 ? (
        <div className="space-y-3 rounded-xl border bg-card p-4">
          <ul className="list-disc space-y-1 pl-5 text-sm text-muted-foreground">
            {types.map((type) => <li key={type}>{CORRECTION_RULES[type].effect}</li>)}
            <li>Rekod asal kekal dalam sejarah. Pembetulan tidak boleh diulang atau diundur.</li>
          </ul>
          <ActionForm action={correctDocumentAction} submitLabel="Sahkan pembetulan">
            <SelectField label="Rekod" name="correctionTarget" options={options} required />
            <Field label="Tarikh pembetulan" name="correctionDate" type="date" defaultValue={todayIso()} required />
            <Field label="Sebab" name="correctionReason" required maxLength={500} />
          </ActionForm>
        </div>
      ) : null}
      {history.length > 0 ? (
        <RecordTable
          columns={["Rekod", "Tindakan", "Tarikh", "Sebab", "Pengguna", "Jurnal songsangan"]}
          rows={history.map((row) => [
            labels.get(`${row.document_type}:${row.document_id}`),
            row.action === "cancel" ? "Dibatalkan" : "Disongsangkan",
            row.effective_date,
            <span key={`${row.id}-r`} className="whitespace-normal">{row.reason}</span>,
            users.get(row.created_by) ?? row.created_by.slice(0, 8),
            row.reversal_journal_id
              ? canReadJournal
                ? <Link key={`${row.id}-j`} href={`/app/journals/${row.reversal_journal_id}`} className="underline">Lihat jurnal</Link>
                : "Ada"
              : "—",
          ])}
        />
      ) : null}
    </section>
  );
}
