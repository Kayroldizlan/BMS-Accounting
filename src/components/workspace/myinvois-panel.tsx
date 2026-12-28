import {
  cancelMyInvoisAction,
  processMyInvoisAction,
  refreshMyInvoisAction,
  rejectMyInvoisAction,
  retryMyInvoisAction,
  saveMyInvoisCredentialsAction,
  setMyInvoisTaxTypeAction,
  submitMyInvoisAction,
} from "@/app/actions/myinvois";
import { Label } from "@/components/ui/label";
import { Textarea } from "@/components/ui/textarea";
import { ActionForm } from "@/components/workspace/action-form";
import { EmptyState } from "@/components/workspace/empty-state";
import { Field, SelectField } from "@/components/workspace/field";
import { InlineStateAction } from "@/components/workspace/inline-state-action";
import { RecordTable } from "@/components/workspace/record-table";
import { StatusBadge } from "@/components/workspace/status-badge";
import type { SessionContext } from "@/lib/auth/session";
import { myInvoisValidationUrl, type MyInvoisEnvironment } from "@/lib/myinvois/config";
import { cancellationWindowOpen } from "@/lib/myinvois/readiness";
import { hasPermission } from "@/lib/workspace/access";
import { companySelect } from "@/lib/workspace/query";

export type SubmissionRow = {
  id: string;
  source_type: string;
  source_id: string;
  environment: MyInvoisEnvironment;
  status: string;
  attempt_count: number;
  last_error: string | null;
  lhdn_uuid: string | null;
  long_id: string | null;
  pending_action?: string | null;
  code_number?: string | null;
  validated_at?: string | null;
  reject_requested_at?: string | null;
  status_reason?: string | null;
};

const SOURCE_LABELS: Record<string, string> = {
  sales_invoice: "Invois",
  sales_credit_note: "Nota kredit",
  sales_debit_note: "Nota debit",
};
const PENDING_LABELS: Record<string, string> = { submit: "Menunggu hantar", poll: "Menunggu semakan", cancel: "Menunggu batal" };
const TAX_TYPES = [
  { value: "01", label: "01 Cukai jualan" },
  { value: "02", label: "02 Cukai perkhidmatan" },
  { value: "03", label: "03 Cukai pelancongan" },
  { value: "04", label: "04 Cukai barangan bernilai tinggi" },
  { value: "05", label: "05 Cukai jualan barangan bernilai rendah" },
  { value: "06", label: "06 Tidak berkenaan" },
];
const POSTED = ["posted", "partially_paid", "paid", "overdue", "credited"];

export async function MyInvoisPanel({
  session,
  companyId,
  environment,
  submissions,
  installed,
  ready,
  serverReady,
}: {
  session: SessionContext;
  companyId: string;
  environment: MyInvoisEnvironment;
  submissions: SubmissionRow[];
  installed: boolean;
  ready: boolean;
  serverReady: boolean;
}) {
  const canSubmit = hasPermission(session, "ar.myinvois.submit");
  const canCancel = hasPermission(session, "einvoice.cancel");
  const canManage = hasPermission(session, "settings.manage");

  const [invoices, creditNotes, debitNotes, rejections, taxCodes] = await Promise.all([
    companySelect<{ id: string; invoice_number: string | null; status: string; is_opening: boolean; total: string }>(
      "sales_invoices", "id, invoice_number, status, is_opening, total", companyId, { column: "invoice_date" }, { column: "status", values: POSTED },
    ),
    companySelect<{ id: string; credit_note_number: string | null; invoice_id: string; total: string }>(
      "sales_credit_notes", "id, credit_note_number, invoice_id, total", companyId, { column: "credit_date" }, { column: "status", values: ["posted"] },
    ),
    companySelect<{ id: string; debit_note_number: string | null; invoice_id: string | null; total: string }>(
      "sales_debit_notes", "id, debit_note_number, invoice_id, total", companyId, { column: "debit_date" }, { column: "status", values: ["posted"] },
    ),
    installed
      ? companySelect<{ id: string; lhdn_uuid: string; reason: string; status: string; issuer_name: string | null; last_error: string | null }>(
          "myinvois_rejections", "id, lhdn_uuid, reason, status, issuer_name, last_error", companyId, { column: "created_at" },
        )
      : [],
    installed && canManage
      ? companySelect<{ id: string; code: string; name: string; myinvois_tax_type: string | null }>(
          "tax_codes", "id, code, name, myinvois_tax_type", companyId, { column: "code", ascending: true },
        )
      : [],
  ]);

  const numbers = new Map<string, string | null>([
    ...invoices.map((row) => [`sales_invoice:${row.id}`, row.invoice_number] as const),
    ...creditNotes.map((row) => [`sales_credit_note:${row.id}`, row.credit_note_number] as const),
    ...debitNotes.map((row) => [`sales_debit_note:${row.id}`, row.debit_note_number] as const),
  ]);
  const label = (row: SubmissionRow) =>
    `${SOURCE_LABELS[row.source_type] ?? row.source_type} ${row.code_number ?? numbers.get(`${row.source_type}:${row.source_id}`) ?? row.source_id.slice(0, 8)}`;

  const current = submissions.filter((row) => row.environment === environment);
  const sent = new Set(current.map((row) => `${row.source_type}:${row.source_id}`));
  const validInvoices = new Set(current.filter((row) => row.source_type === "sales_invoice" && row.status === "valid").map((row) => row.source_id));
  const candidates = [
    ...invoices.filter((row) => !row.is_opening).map((row) => ({ value: `sales_invoice:${row.id}`, label: `Invois ${row.invoice_number} · ${row.total}` })),
    ...creditNotes.filter((row) => validInvoices.has(row.invoice_id)).map((row) => ({ value: `sales_credit_note:${row.id}`, label: `Nota kredit ${row.credit_note_number} · ${row.total}` })),
    ...debitNotes.filter((row) => row.invoice_id && validInvoices.has(row.invoice_id)).map((row) => ({ value: `sales_debit_note:${row.id}`, label: `Nota debit ${row.debit_note_number} · ${row.total}` })),
  ].filter((option) => !sent.has(option.value));
  const cancellable = current.filter(
    (row) => row.status === "valid" && row.pending_action !== "cancel" && (!row.validated_at || cancellationWindowOpen(new Date(row.validated_at))),
  );
  const active = ready && canSubmit;

  const actions = (row: SubmissionRow) => {
    if (!active || row.environment !== environment) return "—";
    if ((row.status === "submitted" || row.status === "valid") && row.pending_action !== "cancel") {
      return <InlineStateAction key={row.id} action={refreshMyInvoisAction} id={row.id} label="Semak status" />;
    }
    if (["failed", "invalid", "cancelled"].includes(row.status) || (row.status === "queued" && !row.pending_action)) {
      return <InlineStateAction key={row.id} action={retryMyInvoisAction} id={row.id} label="Cuba semula" />;
    }
    return "—";
  };

  return (
    <>
      <section className="space-y-3" aria-labelledby="myinvois-submissions">
        <h2 id="myinvois-submissions" className="text-base font-semibold">Penghantaran</h2>
        {!installed ? (
          <p className="text-sm text-muted-foreground">Tindakan MyInvois tersedia selepas migrasi 202612280030 digunakan.</p>
        ) : !ready && (canSubmit || canCancel) ? (
          <p className="text-sm text-muted-foreground">Tindakan hantar, semak, batal, tolak dan cuba semula dikunci sehingga kelayakan, sijil dan penghantaran langsung diaktifkan.</p>
        ) : null}
        {active ? (
          <div className="grid gap-4 rounded-xl border bg-card p-4 md:grid-cols-2">
            {candidates.length > 0 ? (
              <ActionForm action={submitMyInvoisAction} submitLabel={`Hantar ke MyInvois (${environment})`}>
                <SelectField label="Dokumen" name="myinvoisSource" options={candidates} required />
              </ActionForm>
            ) : (
              <p className="text-sm text-muted-foreground">Tiada dokumen baharu untuk dihantar.</p>
            )}
            <ActionForm action={processMyInvoisAction} submitLabel="Proses giliran sekarang">
              <p className="text-sm text-muted-foreground">Memproses kerja MyInvois syarikat ini yang sudah tiba masanya.</p>
            </ActionForm>
          </div>
        ) : null}
        {submissions.length === 0 ? (
          <EmptyState title="Belum ada penghantaran" body="Tiada dokumen MyInvois direkod untuk syarikat ini." />
        ) : (
          <RecordTable
            columns={["Dokumen", "Persekitaran", "Status", "UUID", "Percubaan", "Catatan", "Tindakan"]}
            rows={submissions.map((row) => [
              label(row),
              row.environment,
              <div key={`${row.id}-s`} className="grid gap-1">
                <StatusBadge status={row.status} />
                {row.pending_action ? <span className="text-xs text-muted-foreground">{PENDING_LABELS[row.pending_action]}</span> : null}
                {row.reject_requested_at ? <span className="text-xs text-destructive">Pembeli meminta penolakan</span> : null}
              </div>,
              row.status === "valid" && row.lhdn_uuid && row.long_id ? (
                <a key={`${row.id}-u`} className="underline" href={myInvoisValidationUrl(row.environment, row.lhdn_uuid, row.long_id)} target="_blank" rel="noreferrer">
                  {row.lhdn_uuid}
                </a>
              ) : (
                row.lhdn_uuid ?? "—"
              ),
              String(row.attempt_count),
              <span key={`${row.id}-e`} className="block max-w-sm whitespace-normal">{row.last_error ?? row.status_reason ?? "—"}</span>,
              actions(row),
            ])}
          />
        )}
      </section>

      {ready && canCancel && cancellable.length > 0 ? (
        <section className="space-y-3 rounded-xl border bg-card p-4" aria-labelledby="myinvois-cancel">
          <h2 id="myinvois-cancel" className="text-base font-semibold">Batal dokumen MyInvois</h2>
          <p className="text-sm text-muted-foreground">Pembatalan hanya dibenarkan dalam 72 jam selepas pengesahan. Rekod perakaunan tidak berubah.</p>
          <ActionForm action={cancelMyInvoisAction} submitLabel="Batal di MyInvois">
            <SelectField label="Dokumen" name="cancelSubmission" options={cancellable.map((row) => ({ value: row.id, label: label(row) }))} required />
            <Field label="Sebab pembatalan" name="cancelReason" required maxLength={300} />
          </ActionForm>
        </section>
      ) : null}

      {installed && ((ready && canCancel) || rejections.length > 0) ? (
        <section className="space-y-3" aria-labelledby="myinvois-reject">
          <h2 id="myinvois-reject" className="text-base font-semibold">Tolak dokumen diterima</h2>
          {ready && canCancel ? (
            <div className="space-y-3 rounded-xl border bg-card p-4">
              <p className="text-sm text-muted-foreground">Minta pembekal membatalkan e-Invois yang diterima. Dibenarkan sekali dalam 72 jam selepas pengesahan.</p>
              <ActionForm action={rejectMyInvoisAction} submitLabel="Tolak dokumen">
                <Field label="UUID dokumen diterima" name="rejectUuid" required maxLength={40} />
                <Field label="Sebab penolakan" name="rejectReason" required maxLength={300} />
              </ActionForm>
            </div>
          ) : null}
          {rejections.length > 0 ? (
            <RecordTable
              columns={["UUID", "Pengeluar", "Status", "Sebab", "Ralat"]}
              rows={rejections.map((row) => [
                row.lhdn_uuid,
                row.issuer_name ?? "—",
                <StatusBadge key={row.id} status={row.status} />,
                <span key={`${row.id}-r`} className="whitespace-normal">{row.reason}</span>,
                <span key={`${row.id}-e`} className="whitespace-normal">{row.last_error ?? "—"}</span>,
              ])}
            />
          ) : null}
        </section>
      ) : null}

      {taxCodes.length > 0 ? (
        <section className="space-y-3" aria-labelledby="myinvois-tax">
          <h2 id="myinvois-tax" className="text-base font-semibold">Jenis cukai MyInvois</h2>
          <RecordTable
            columns={["Kod cukai", "Jenis MyInvois"]}
            rows={taxCodes.map((row) => [`${row.code} · ${row.name}`, TAX_TYPES.find((type) => type.value === row.myinvois_tax_type)?.label ?? "Belum ditetapkan"])}
          />
          <ActionForm action={setMyInvoisTaxTypeAction} submitLabel="Simpan jenis cukai">
            <SelectField label="Kod cukai" name="taxCodeId" options={taxCodes.map((row) => ({ value: row.id, label: `${row.code} · ${row.name}` }))} required />
            <SelectField label="Jenis cukai MyInvois" name="taxType" options={TAX_TYPES} />
          </ActionForm>
        </section>
      ) : null}

      {installed && canManage ? (
        <section className="space-y-3 rounded-xl border bg-card p-4" aria-labelledby="myinvois-credentials">
          <h2 id="myinvois-credentials" className="text-base font-semibold">Kelayakan MyInvois ({environment})</h2>
          {serverReady ? (
            <ActionForm action={saveMyInvoisCredentialsAction} submitLabel="Simpan kelayakan">
              <p className="text-sm text-muted-foreground">Nilai disulitkan sebelum disimpan dan tidak dipaparkan semula.</p>
              <Field label="Client ID" name="clientId" required maxLength={200} />
              <Field label="Client secret" name="clientSecret" type="password" required maxLength={500} />
              <div className="grid gap-1.5">
                <Label htmlFor="certificate">Sijil tandatangan (PEM)</Label>
                <Textarea id="certificate" name="certificate" required maxLength={20000} autoComplete="off" spellCheck={false} />
              </div>
              <div className="grid gap-1.5">
                <Label htmlFor="privateKey">Kunci peribadi (PEM tanpa kata laluan)</Label>
                <Textarea id="privateKey" name="privateKey" required maxLength={20000} autoComplete="off" spellCheck={false} />
              </div>
            </ActionForm>
          ) : (
            <p className="text-sm text-muted-foreground">Tetapkan APP_ENCRYPTION_KEY dan kunci pelayan Supabase sebelum menyimpan kelayakan.</p>
          )}
        </section>
      ) : null}
    </>
  );
}
