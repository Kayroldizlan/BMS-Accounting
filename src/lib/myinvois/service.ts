import "server-only";

import type { ArMyInvoisSource } from "@/lib/myinvois/ar-mapping";
import type { MyInvoisEnvironment } from "@/lib/myinvois/config";
import { myInvoisRuntime, processMyInvoisQueue } from "@/lib/myinvois/runtime";
import { buildMyInvoisXml, type MyInvoisSourceDocument } from "@/lib/myinvois/xml";
import { createReadClient } from "@/lib/supabase/read";

export const MYINVOIS_MIGRATION_MISSING = "Pemprosesan MyInvois memerlukan migrasi 202612280030.";

function isMissing(error: { code?: string; message: string }) {
  return error.code === "PGRST202" || error.code === "42883" || error.message.includes("Could not find the function");
}

async function rpc<T>(name: string, args: Record<string, unknown>): Promise<T> {
  const supabase = await createReadClient();
  const { data, error } = await supabase.rpc(name, args);
  if (error) throw new Error(isMissing(error) ? MYINVOIS_MIGRATION_MISSING : error.message);
  return data as T;
}

export type CredentialStatus = {
  configured: boolean;
  has_certificate?: boolean;
  certificate_expires_at?: string | null;
  certificate_subject?: string | null;
  updated_at?: string;
};

/** Returns null when the processing migration is not installed. */
export async function readCredentialStatus(companyId: string, environment: MyInvoisEnvironment): Promise<CredentialStatus | null> {
  const supabase = await createReadClient();
  const { data, error } = await supabase.rpc("myinvois_credential_status", { p_company_id: companyId, p_environment: environment });
  if (error) {
    if (isMissing(error)) return null;
    throw new Error(error.message);
  }
  return data && typeof data === "object" && !Array.isArray(data) ? (data as CredentialStatus) : null;
}

async function requireLive(companyId: string, environment: MyInvoisEnvironment) {
  const runtime = myInvoisRuntime();
  if (environment !== runtime.environment) throw new Error(`Persekitaran MyInvois aktif ialah ${runtime.environment}.`);
  if (!runtime.live) throw new Error("Penghantaran langsung MyInvois dimatikan pada pelayan ini.");
  if (!runtime.serverReady) throw new Error("Pelayan MyInvois belum dikonfigurasi.");
  const status = await readCredentialStatus(companyId, environment);
  if (!status) throw new Error(MYINVOIS_MIGRATION_MISSING);
  if (!status.configured || !status.has_certificate) throw new Error("Kelayakan dan sijil MyInvois syarikat belum disimpan.");
}

async function kick(companyId: string) {
  try {
    await processMyInvoisQueue({ companyId, limit: 3, budgetMs: 20_000 });
  } catch {
    // The request stays queued for the scheduled worker.
    console.error("MyInvois queue processing did not complete");
  }
}

export async function submitToMyInvois(companyId: string, sourceType: ArMyInvoisSource, sourceId: string, environment: MyInvoisEnvironment) {
  // Permission is checked by the database before any configuration detail is returned.
  const source = await rpc<MyInvoisSourceDocument>("preview_myinvois_document", {
    p_company_id: companyId,
    p_source_type: sourceType,
    p_source_id: sourceId,
    p_environment: environment,
  });
  await requireLive(companyId, environment);
  buildMyInvoisXml(source, new Date());
  const id = await rpc<string>("queue_myinvois_submission", {
    p_company_id: companyId,
    p_source_type: sourceType,
    p_source_id: sourceId,
    p_environment: environment,
  });
  await kick(companyId);
  return id;
}

export async function actOnMyInvois(submissionId: string, action: "retry" | "refresh" | "cancel", reason?: string) {
  const supabase = await createReadClient();
  const { data: row } = await supabase
    .from("ar_myinvois_submissions")
    .select("id, company_id, environment")
    .eq("id", submissionId)
    .maybeSingle();
  if (!row) throw new Error("permission denied: MyInvois submission");
  const permission = action === "cancel" ? "einvoice.cancel" : "ar.myinvois.submit";
  const allowed = await rpc<boolean>("has_permission", { p_company_id: row.company_id, p_permission: permission });
  if (!allowed) throw new Error(`permission denied: ${permission}`);
  await requireLive(row.company_id, row.environment);
  await rpc("request_myinvois_action", { p_submission_id: submissionId, p_action: action, p_reason: reason ?? null });
  await kick(row.company_id);
}

export async function rejectMyInvois(companyId: string, environment: MyInvoisEnvironment, uuid: string, reason: string) {
  const allowed = await rpc<boolean>("has_permission", { p_company_id: companyId, p_permission: "einvoice.cancel" });
  if (!allowed) throw new Error("permission denied: einvoice.cancel");
  await requireLive(companyId, environment);
  const id = await rpc<string>("request_myinvois_rejection", {
    p_company_id: companyId,
    p_environment: environment,
    p_uuid: uuid,
    p_reason: reason,
  });
  await kick(companyId);
  return id;
}

export async function setMyInvoisTaxType(taxCodeId: string, taxType: string | null) {
  await rpc("set_myinvois_tax_type", { p_tax_code_id: taxCodeId, p_tax_type: taxType });
}
