import "server-only";

import { decryptSecret, encryptSecret } from "@/lib/crypto/secrets";
import { readServerEnv } from "@/lib/env";
import { MyInvoisClient } from "@/lib/myinvois/client";
import { liveSubmissionEnabled, type MyInvoisEnvironment } from "@/lib/myinvois/config";
import { loadSigner } from "@/lib/myinvois/signature";
import {
  MyInvoisSetupError,
  runMyInvoisWorker,
  type CompanyConnection,
  type MyInvoisJob,
  type MyInvoisRejection,
  type MyInvoisStore,
} from "@/lib/myinvois/worker";
import type { MyInvoisSourceDocument } from "@/lib/myinvois/xml";
import { createAdminClient } from "@/lib/supabase/admin";

type Admin = ReturnType<typeof createAdminClient>;

async function call<T>(admin: Admin, name: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await admin.rpc(name, args);
  if (error) throw new Error(error.message);
  return data as T;
}

export function myInvoisRuntime() {
  const env = readServerEnv();
  return {
    environment: env.MYINVOIS_ENVIRONMENT as MyInvoisEnvironment,
    live: liveSubmissionEnabled(env),
    serverReady: Boolean(env.APP_ENCRYPTION_KEY && (env.SUPABASE_SECRET_KEY || env.SUPABASE_SERVICE_ROLE_KEY)),
  };
}

/** Binds ciphertext to its company, environment, and field so values cannot be swapped. */
function seal(scope: string, value: string) {
  return encryptSecret(JSON.stringify({ scope, value }));
}

function open(scope: string, payload: string): string {
  try {
    const parsed = JSON.parse(decryptSecret(payload)) as { scope?: string; value?: string };
    if (parsed.scope !== scope || typeof parsed.value !== "string") throw new Error("scope");
    return parsed.value;
  } catch {
    throw new MyInvoisSetupError("Stored MyInvois credentials could not be decrypted");
  }
}

const scopeOf = (companyId: string, environment: MyInvoisEnvironment, field: string) => `myinvois:${companyId}:${environment}:${field}`;

export async function saveMyInvoisCredentials(input: {
  companyId: string;
  environment: MyInvoisEnvironment;
  actor: string;
  clientId: string;
  clientSecret: string;
  certificate: string;
  privateKey: string;
}) {
  const signer = loadSigner(input.certificate, input.privateKey);
  const admin = createAdminClient();
  const identity = await call<{ tin: string | null; registration_no: string | null } | null>(admin, "myinvois_company_identity", {
    p_company_id: input.companyId,
  });
  const normalize = (value: string | null | undefined) => (value ?? "").replace(/[\s-]/g, "").toUpperCase();
  if (!identity?.tin || normalize(signer.tin) !== normalize(identity.tin)) {
    throw new Error("MyInvois signing certificate TIN does not match the company TIN");
  }
  if (signer.registrationNo && normalize(signer.registrationNo) !== normalize(identity.registration_no)) {
    throw new Error("MyInvois signing certificate registration number does not match the company");
  }
  const sealed = (field: string, value: string) => seal(scopeOf(input.companyId, input.environment, field), value);
  await call(admin, "store_myinvois_credentials", {
    p_company_id: input.companyId,
    p_environment: input.environment,
    p_actor: input.actor,
    p_client_id: sealed("client_id", input.clientId),
    p_client_secret: sealed("client_secret", input.clientSecret),
    p_certificate: sealed("certificate", input.certificate),
    p_private_key: sealed("private_key", input.privateKey),
    p_expires_at: signer.expiresAt.toISOString(),
    p_subject: signer.subject.slice(0, 200),
  });
}

function supabaseStore(admin: Admin): MyInvoisStore {
  const lease = (job: MyInvoisJob) => ({ p_submission_id: job.id, p_lease: job.lease_token });
  return {
    claimJobs: (environment, limit, companyId) =>
      call(admin, "claim_myinvois_jobs", { p_environment: environment, p_limit: limit, p_company_id: companyId ?? null }),
    payload: (job) => call(admin, "myinvois_job_payload", lease(job)),
    source: (job) =>
      call<MyInvoisSourceDocument>(admin, "myinvois_source_document", {
        p_company_id: job.company_id,
        p_source_type: job.source_type,
        p_source_id: job.source_id,
        p_environment: job.environment,
      }),
    beginDispatch: (job, payload) =>
      call(admin, "begin_myinvois_dispatch", {
        ...lease(job),
        p_code_number: payload?.codeNumber ?? null,
        p_xml: payload?.xml ?? null,
        p_hash: payload?.hash ?? null,
        p_issued_at: payload?.issuedAt ?? null,
      }),
    discardPayload: (job) => call(admin, "discard_myinvois_payload", lease(job)),
    finishJob: (job, result) => call(admin, "finish_myinvois_job", { ...lease(job), p_result: result }),
    claimRejections: (environment, limit, companyId) =>
      call<MyInvoisRejection[]>(admin, "claim_myinvois_rejections", {
        p_environment: environment,
        p_limit: limit,
        p_company_id: companyId ?? null,
      }),
    finishRejection: (rejection, result) =>
      call(admin, "finish_myinvois_rejection", { p_id: rejection.id, p_lease: rejection.lease_token, p_result: result }),
  };
}

async function connect(admin: Admin, companyId: string, environment: MyInvoisEnvironment): Promise<CompanyConnection> {
  const stored = await call<Record<string, string | null> | null>(admin, "load_myinvois_credentials", {
    p_company_id: companyId,
    p_environment: environment,
  });
  if (!stored?.client_id || !stored.client_secret || !stored.certificate || !stored.private_key) {
    throw new MyInvoisSetupError(`MyInvois ${environment} credentials and signing certificate are not configured for this company`);
  }
  const read = (field: string) => open(scopeOf(companyId, environment, field), stored[field] as string);
  let signer;
  try {
    signer = loadSigner(read("certificate"), read("private_key"));
  } catch (error) {
    throw new MyInvoisSetupError(error instanceof Error ? error.message : "MyInvois signing certificate is invalid");
  }
  const api = new MyInvoisClient(
    environment,
    (exchange) => call<void>(admin, "record_myinvois_exchange", { p_company_id: companyId, p_environment: environment, p_exchange: exchange }),
    fetch,
    { clientId: read("client_id"), clientSecret: read("client_secret") },
  );
  return { api, signer };
}

export async function processMyInvoisQueue(options: { companyId?: string; limit?: number; budgetMs?: number } = {}) {
  const runtime = myInvoisRuntime();
  if (!runtime.live) return { enabled: false, processed: 0, failed: 0 };
  if (!runtime.serverReady) throw new Error("MyInvois worker needs APP_ENCRYPTION_KEY and a Supabase server key");
  const admin = createAdminClient();
  const result = await runMyInvoisWorker(
    { store: supabaseStore(admin), connect: (companyId) => connect(admin, companyId, runtime.environment) },
    { environment: runtime.environment, ...options },
  );
  return { enabled: true, ...result };
}
