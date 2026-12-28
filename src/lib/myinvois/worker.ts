import "server-only";

import { MYINVOIS_TYPE_CODES, type ArMyInvoisSource } from "@/lib/myinvois/ar-mapping";
import { MyInvoisLoginError, type MyInvoisClient, type MyInvoisResponse } from "@/lib/myinvois/client";
import { retryDelaySeconds, type MyInvoisEnvironment } from "@/lib/myinvois/config";
import { signMyInvoisXml, submissionDocument, type SigningIdentity } from "@/lib/myinvois/signature";
import { buildMyInvoisXml, MyInvoisDocumentError, type MyInvoisSourceDocument } from "@/lib/myinvois/xml";

export type MyInvoisJob = {
  id: string;
  company_id: string;
  source_type: ArMyInvoisSource;
  source_id: string;
  environment: MyInvoisEnvironment;
  status: "queued" | "submitted" | "valid" | "invalid" | "cancelled" | "failed";
  pending_action: "submit" | "poll" | "cancel";
  lease_token: string;
  retry_count: number;
  code_number: string | null;
  issued_at: string | null;
  dispatched_at: string | null;
  submission_uid: string | null;
  lhdn_uuid: string | null;
  action_reason: string | null;
};

export type MyInvoisRejection = {
  id: string;
  company_id: string;
  lhdn_uuid: string;
  reason: string;
  lease_token: string;
  retry_count: number;
};

export type JobResult = {
  status?: MyInvoisJob["status"];
  next_action?: MyInvoisJob["pending_action"] | null;
  delay_seconds?: number;
  retry?: boolean;
  submission_uid?: string;
  uuid?: string;
  long_id?: string;
  validated_at?: string;
  cancelled_at?: string;
  reject_requested_at?: string;
  status_reason?: string;
  clear_dispatch?: boolean;
  error?: string | null;
  response?: unknown;
  http_status?: number;
};

export type RejectionResult = {
  status: "pending" | "requested" | "failed";
  internal_id?: string;
  issuer_name?: string;
  error?: string | null;
  delay_seconds?: number;
};

export type MyInvoisStore = {
  claimJobs(environment: MyInvoisEnvironment, limit: number, companyId?: string): Promise<MyInvoisJob[]>;
  payload(job: MyInvoisJob): Promise<string | null>;
  source(job: MyInvoisJob): Promise<MyInvoisSourceDocument>;
  beginDispatch(job: MyInvoisJob, payload?: { codeNumber: string; xml: string; hash: string; issuedAt: string }): Promise<void>;
  discardPayload(job: MyInvoisJob): Promise<void>;
  finishJob(job: MyInvoisJob, result: JobResult): Promise<void>;
  claimRejections(environment: MyInvoisEnvironment, limit: number, companyId?: string): Promise<MyInvoisRejection[]>;
  finishRejection(rejection: MyInvoisRejection, result: RejectionResult): Promise<void>;
};

export type MyInvoisApi = Pick<
  MyInvoisClient,
  "login" | "submitDocuments" | "getSubmission" | "getDocumentDetails" | "searchDocuments" | "cancelDocument" | "rejectDocument"
>;

export type CompanyConnection = {
  api: MyInvoisApi;
  signer: SigningIdentity & { tin?: string | null; registrationNo?: string | null };
};

export class MyInvoisSetupError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "MyInvoisSetupError";
  }
}

export type WorkerDeps = {
  store: MyInvoisStore;
  connect: (companyId: string) => Promise<CompanyConnection>;
  now?: () => Date;
  sleep?: (ms: number) => Promise<void>;
};

const MAX_RETRIES = 8;
const POLL_ATTEMPTS = 3;
const POLL_INTERVAL_MS = 4_000;
/** LHDN rejects documents issued more than 72 hours earlier. */
const MAX_PAYLOAD_AGE_MS = 48 * 60 * 60 * 1000;

type Json = Record<string, unknown>;
const obj = (value: unknown): Json => (value && typeof value === "object" && !Array.isArray(value) ? (value as Json) : {});
const arr = (value: unknown): Json[] => (Array.isArray(value) ? value.map(obj) : []);
const str = (value: unknown): string | undefined => (typeof value === "string" && value.trim() ? value : undefined);
const date = (value: unknown): string | undefined => {
  const text = str(value);
  return text && Number.isFinite(Date.parse(text)) ? new Date(text).toISOString() : undefined;
};

export function describeMyInvoisError(body: unknown, fallback: string): string {
  const parts: string[] = [];
  const walk = (value: unknown, depth: number) => {
    if (depth > 5 || parts.length > 12) return;
    if (typeof value === "string") {
      if (value.trim()) parts.push(value.trim());
      return;
    }
    if (Array.isArray(value)) {
      value.forEach((item) => walk(item, depth + 1));
      return;
    }
    const node = obj(value);
    const code = str(node.errorCode) ?? str(node.code);
    const message = str(node.errorMS) ?? str(node.errorMs) ?? str(node.error) ?? str(node.message) ?? str(node.error_description);
    if (code || message) parts.push([code, message].filter(Boolean).join(": "));
    if (node.error && typeof node.error === "object") walk(node.error, depth + 1);
    walk(node.innerError ?? node.details, depth + 1);
  };
  walk(body, 0);
  const text = [...new Set(parts)].join("; ");
  return (text || fallback).slice(0, 2000);
}

function errorCodes(body: unknown): string[] {
  const codes: string[] = [];
  const walk = (value: unknown, depth: number) => {
    if (!value || typeof value !== "object" || depth > 5) return;
    if (Array.isArray(value)) return value.forEach((item) => walk(item, depth + 1));
    const node = value as Json;
    const code = str(node.errorCode) ?? str(node.code);
    if (code) codes.push(code);
    walk(node.error, depth + 1);
    walk(node.innerError ?? node.details, depth + 1);
  };
  walk(body, 0);
  return codes;
}

const transient = (status: number) => status === 401 || status === 408 || status === 429 || status >= 500;
const ok = (status: number) => status >= 200 && status < 300;
const failure = (response: MyInvoisResponse) => describeMyInvoisError(response.body, `MyInvois returned HTTP ${response.status}`);

function retryLater(job: MyInvoisJob, error: string, response?: MyInvoisResponse, extra: Partial<JobResult> = {}): JobResult {
  const base = { error, http_status: response?.status, ...extra };
  if (job.retry_count + 1 >= MAX_RETRIES) {
    return job.status === "queued" ? { ...base, status: "failed", next_action: null } : { ...base, next_action: null };
  }
  return {
    ...base,
    next_action: job.pending_action,
    delay_seconds: retryDelaySeconds(job.retry_count, response?.retryAfter),
    retry: true,
  };
}

function summary(document: Json) {
  return {
    uuid: str(document.uuid),
    submissionUid: str(document.submissionUid) ?? str(document.submissionUID),
    internalId: str(document.internalId),
    status: str(document.status),
    longId: str(document.longId),
    dateTimeIssued: date(document.dateTimeIssued),
    dateTimeValidated: date(document.dateTimeValidated),
    cancelDateTime: date(document.cancelDateTime),
    rejectRequestDateTime: date(document.rejectRequestDateTime),
    documentStatusReason: str(document.documentStatusReason),
  };
}
type Summary = ReturnType<typeof summary>;

async function statusResult(job: MyInvoisJob, api: MyInvoisApi, document: Summary, httpStatus: number): Promise<JobResult> {
  const common: JobResult = {
    submission_uid: document.submissionUid ?? job.submission_uid ?? undefined,
    uuid: document.uuid ?? job.lhdn_uuid ?? undefined,
    long_id: document.longId,
    validated_at: document.dateTimeValidated,
    cancelled_at: document.cancelDateTime,
    reject_requested_at: document.rejectRequestDateTime,
    status_reason: document.documentStatusReason,
    response: document,
    http_status: httpStatus,
    next_action: null,
  };
  switch (document.status?.toLowerCase()) {
    case "valid":
      if (!common.long_id || !common.uuid) return retryLater(job, "MyInvois has not returned the validation link yet");
      return { ...common, status: "valid" };
    case "cancelled":
      return { ...common, status: "cancelled" };
    case "invalid": {
      let error = "MyInvois marked the document invalid";
      if (common.uuid) {
        try {
          const details = await api.getDocumentDetails(common.uuid);
          const steps = arr(obj(obj(details.body).validationResults).validationSteps).filter(
            (step) => String(step.status).toLowerCase() === "invalid",
          );
          if (steps.length > 0) {
            error = steps.map((step) => describeMyInvoisError(step.error, str(step.name) ?? "Invalid")).join("; ").slice(0, 2000);
          }
        } catch {
          // Keep the generic message when details are unavailable.
        }
      }
      return { ...common, status: "invalid", error };
    }
    case "submitted":
      return { ...common, status: "submitted", next_action: "poll", delay_seconds: 10 };
    default:
      return retryLater(job, `Unrecognised MyInvois status ${document.status ?? "(none)"}`);
  }
}

const utc = (value: Date) => `${value.toISOString().slice(0, 19)}Z`;

/** Looks up a document whose earlier dispatch has an unknown outcome. */
async function findDispatched(job: MyInvoisJob, api: MyInvoisApi): Promise<{ found: Summary | null } | { error: MyInvoisResponse }> {
  const issued = new Date(job.issued_at ?? job.dispatched_at ?? Date.now());
  for (let page = 1; page <= 5; page += 1) {
    const response = await api.searchDocuments({
      issueDateFrom: utc(new Date(issued.getTime() - 60_000)),
      issueDateTo: utc(new Date(issued.getTime() + 60_000)),
      invoiceDirection: "Sent",
      documentType: MYINVOIS_TYPE_CODES[job.source_type],
      pageSize: "100",
      pageNo: String(page),
    });
    if (!ok(response.status)) return { error: response };
    const body = obj(response.body);
    const match = arr(body.result)
      .map(summary)
      .find(
        (document) =>
          document.internalId === job.code_number &&
          (!document.dateTimeIssued || Math.abs(Date.parse(document.dateTimeIssued) - issued.getTime()) < 1_000),
      );
    if (match) return { found: match };
    const pages = Number(obj(body.metadata).totalPages ?? 1);
    if (!(page < pages)) return { found: null };
  }
  // Too many documents to be sure; do not resend blindly.
  return { error: { status: 503, body: { error: "Could not confirm the earlier MyInvois submission" } } };
}

function assertSignerMatches(source: MyInvoisSourceDocument, signer: CompanyConnection["signer"]) {
  const normalize = (value: string | null | undefined) => (value ?? "").replace(/[\s-]/g, "").toUpperCase();
  if (!signer.tin || normalize(signer.tin) !== normalize(source.supplier.tin)) {
    throw new MyInvoisSetupError("MyInvois signing certificate TIN does not match the company TIN");
  }
  if (signer.registrationNo && normalize(signer.registrationNo) !== normalize(source.supplier.registration_no)) {
    throw new MyInvoisSetupError("MyInvois signing certificate registration number does not match the company");
  }
}

async function submit(job: MyInvoisJob, connection: CompanyConnection, deps: WorkerDeps): Promise<JobResult> {
  const { api, signer } = connection;
  const now = deps.now ?? (() => new Date());
  let xml = job.dispatched_at ? await deps.store.payload(job) : null;
  let codeNumber = job.code_number ?? "";
  let fresh: { codeNumber: string; xml: string; hash: string; issuedAt: string } | undefined;

  if (job.dispatched_at) {
    const lookup = await findDispatched(job, api);
    if ("error" in lookup) return retryLater(job, failure(lookup.error), lookup.error);
    if (lookup.found) return statusResult(job, api, lookup.found, 200);
    const age = now().getTime() - new Date(job.issued_at ?? job.dispatched_at).getTime();
    if (!xml || age > MAX_PAYLOAD_AGE_MS) {
      await deps.store.discardPayload(job);
      xml = null;
    }
  }

  if (!xml) {
    const source = await deps.store.source(job);
    const issuedAt = new Date(Math.floor(now().getTime() / 1000) * 1000);
    const root = buildMyInvoisXml(source, issuedAt);
    assertSignerMatches(source, signer);
    xml = signMyInvoisXml(root, signer, issuedAt);
    codeNumber = root.children?.find((child) => child.name === "cbc:ID")?.text ?? "";
    fresh = { codeNumber, xml, hash: submissionDocument(codeNumber, xml).documentHash, issuedAt: issuedAt.toISOString() };
  }

  const document = submissionDocument(codeNumber, xml);
  // Authenticate first so a login failure never leaves an uncertain dispatch.
  await api.login();
  await deps.store.beginDispatch(job, fresh);

  let response: MyInvoisResponse;
  try {
    response = await api.submitDocuments([document]);
  } catch {
    return retryLater(job, "MyInvois submission outcome is unknown; it will be checked before resending");
  }
  const body = obj(response.body);
  const submissionUid = str(body.submissionUID) ?? str(body.submissionUid);

  if (ok(response.status)) {
    const accepted = arr(body.acceptedDocuments).find((item) => item.invoiceCodeNumber === codeNumber) ?? arr(body.acceptedDocuments)[0];
    if (accepted && str(accepted.uuid) && submissionUid) {
      return {
        status: "submitted",
        next_action: "poll",
        delay_seconds: 3,
        submission_uid: submissionUid,
        uuid: str(accepted.uuid),
        http_status: response.status,
        response: { submissionUid, uuid: accepted.uuid },
      };
    }
    const rejected = arr(body.rejectedDocuments)[0];
    if (rejected) {
      return {
        status: "invalid",
        next_action: null,
        submission_uid: submissionUid,
        error: describeMyInvoisError(rejected.error, "MyInvois rejected the document"),
        http_status: response.status,
        response: rejected,
      };
    }
    return retryLater(job, "MyInvois accepted the request without a document ID", response);
  }
  if (response.status === 422) {
    return retryLater(job, "MyInvois reported a duplicate submission; checking the earlier result", {
      ...response,
      retryAfter: response.retryAfter ?? 600,
    });
  }
  if (transient(response.status)) return retryLater(job, failure(response), response);
  return { status: "failed", next_action: null, clear_dispatch: true, error: failure(response), http_status: response.status, response: response.body };
}

async function poll(job: MyInvoisJob, api: MyInvoisApi, deps: WorkerDeps): Promise<JobResult> {
  if (!job.submission_uid) return { next_action: null, error: "MyInvois submission UID is missing" };
  const sleep = deps.sleep ?? ((ms: number) => new Promise<void>((resolve) => setTimeout(resolve, ms)));
  for (let attempt = 1; ; attempt += 1) {
    const response = await api.getSubmission(job.submission_uid);
    if (!ok(response.status)) {
      return transient(response.status) ? retryLater(job, failure(response), response) : { next_action: null, error: failure(response), http_status: response.status };
    }
    const documents = arr(obj(response.body).documentSummary).map(summary);
    const document = documents.find((item) => item.uuid === job.lhdn_uuid) ?? documents.find((item) => item.internalId === job.code_number);
    const pending = !document || document.status?.toLowerCase() === "submitted";
    if (pending && attempt < POLL_ATTEMPTS) {
      await sleep(POLL_INTERVAL_MS);
      continue;
    }
    if (!document) return retryLater(job, "MyInvois submission does not list this document yet", response);
    const result = await statusResult(job, api, { ...document, submissionUid: document.submissionUid ?? job.submission_uid }, response.status);
    if (result.status === "submitted") {
      const waited = job.retry_count;
      return { ...result, retry: true, delay_seconds: Math.min(300, 10 * 2 ** Math.min(waited, 5)) };
    }
    return result;
  }
}

async function cancel(job: MyInvoisJob, api: MyInvoisApi, deps: WorkerDeps): Promise<JobResult> {
  if (!job.lhdn_uuid || !job.action_reason) return { next_action: null, error: "MyInvois cancellation details are missing" };
  const response = await api.cancelDocument(job.lhdn_uuid, job.action_reason);
  const body = obj(response.body);
  if (ok(response.status) && !body.error) {
    return {
      status: "cancelled",
      next_action: null,
      cancelled_at: (deps.now ?? (() => new Date()))().toISOString(),
      status_reason: job.action_reason,
      http_status: response.status,
      response: { uuid: body.uuid, status: body.status },
    };
  }
  if (transient(response.status)) return retryLater(job, failure(response), response);
  if (errorCodes(response.body).includes("IncorrectState") && job.submission_uid) {
    // An earlier attempt may already have cancelled it.
    const check = await api.getSubmission(job.submission_uid);
    const document = arr(obj(check.body).documentSummary).map(summary).find((item) => item.uuid === job.lhdn_uuid);
    if (document?.status?.toLowerCase() === "cancelled") return statusResult(job, api, document, check.status);
  }
  return { next_action: null, error: failure(response), http_status: response.status, response: response.body };
}

function describeThrown(error: unknown): string {
  if (error instanceof MyInvoisDocumentError || error instanceof MyInvoisSetupError || error instanceof MyInvoisLoginError) return error.message;
  if (error instanceof Error && (error.name === "TimeoutError" || error.name === "AbortError" || error.name === "TypeError")) {
    return "MyInvois could not be reached";
  }
  if (error instanceof Error && /^(MyInvois|posted MyInvois|receivable account)/.test(error.message)) return error.message.slice(0, 500);
  return "MyInvois processing failed";
}

export async function processJob(job: MyInvoisJob, deps: WorkerDeps): Promise<JobResult> {
  try {
    const connection = await deps.connect(job.company_id);
    if (job.pending_action === "submit") return await submit(job, connection, deps);
    if (job.pending_action === "poll") return await poll(job, connection.api, deps);
    return await cancel(job, connection.api, deps);
  } catch (error) {
    const message = describeThrown(error);
    const permanent =
      error instanceof MyInvoisDocumentError ||
      error instanceof MyInvoisSetupError ||
      (error instanceof MyInvoisLoginError && !transient(error.status));
    if (permanent) {
      return job.status === "queued" ? { status: "failed", next_action: null, error: message } : { next_action: null, error: message };
    }
    return retryLater(job, message, error instanceof MyInvoisLoginError ? { status: error.status, body: null, retryAfter: error.retryAfter } : undefined);
  }
}

export async function processRejection(rejection: MyInvoisRejection, deps: WorkerDeps): Promise<RejectionResult> {
  const later = (error: string, retryAfter?: number | null): RejectionResult =>
    rejection.retry_count + 1 >= MAX_RETRIES
      ? { status: "failed", error }
      : { status: "pending", error, delay_seconds: retryDelaySeconds(rejection.retry_count, retryAfter) };
  try {
    const { api } = await deps.connect(rejection.company_id);
    const now = (deps.now ?? (() => new Date()))();
    // Only documents received by this company within the rejection window qualify.
    const lookup = await api.searchDocuments({
      uuid: rejection.lhdn_uuid,
      invoiceDirection: "Received",
      submissionDateFrom: utc(new Date(now.getTime() - 7 * 24 * 60 * 60 * 1000)),
      submissionDateTo: utc(new Date(now.getTime() + 60_000)),
      pageSize: "10",
      pageNo: "1",
    });
    if (!ok(lookup.status)) return transient(lookup.status) ? later(failure(lookup), lookup.retryAfter) : { status: "failed", error: failure(lookup) };
    const raw = arr(obj(lookup.body).result).find((item) => String(item.uuid).toUpperCase() === rejection.lhdn_uuid.toUpperCase());
    if (!raw) return { status: "failed", error: "No received MyInvois document with this UUID was found in the last 7 days" };
    const document = summary(raw);
    const info = { internal_id: document.internalId, issuer_name: str(raw.issuerName) ?? str(raw.supplierName) };
    if (document.rejectRequestDateTime) {
      return rejection.retry_count > 0
        ? { ...info, status: "requested" }
        : { ...info, status: "failed", error: "This MyInvois document was already rejected" };
    }
    if (document.status?.toLowerCase() !== "valid") return { ...info, status: "failed", error: "Only a valid MyInvois document can be rejected" };
    const response = await api.rejectDocument(rejection.lhdn_uuid, rejection.reason);
    if (ok(response.status) && !obj(response.body).error) return { ...info, status: "requested" };
    if (transient(response.status)) return { ...info, ...later(failure(response), response.retryAfter) };
    return { ...info, status: "failed", error: failure(response) };
  } catch (error) {
    const message = describeThrown(error);
    if (error instanceof MyInvoisSetupError || (error instanceof MyInvoisLoginError && !transient(error.status))) {
      return { status: "failed", error: message };
    }
    return later(message, error instanceof MyInvoisLoginError ? error.retryAfter : null);
  }
}

export async function runMyInvoisWorker(
  deps: WorkerDeps,
  options: { environment: MyInvoisEnvironment; companyId?: string; limit?: number; budgetMs?: number },
): Promise<{ processed: number; failed: number }> {
  const started = Date.now();
  const budget = options.budgetMs ?? 45_000;
  const connections = new Map<string, Promise<CompanyConnection>>();
  const cached: WorkerDeps = {
    ...deps,
    connect: (companyId) => {
      let connection = connections.get(companyId);
      if (!connection) {
        connection = deps.connect(companyId);
        connections.set(companyId, connection);
      }
      return connection;
    },
  };
  let processed = 0;
  let failed = 0;
  const limit = options.limit ?? 10;
  // Claim one at a time so no lease is held by work this run will not reach.
  while (processed + failed < limit && Date.now() - started < budget) {
    const [job] = await deps.store.claimJobs(options.environment, 1, options.companyId);
    if (!job) break;
    const result = await processJob(job, cached);
    try {
      await deps.store.finishJob(job, result);
      processed += 1;
    } catch {
      failed += 1;
      console.error(`MyInvois job ${job.id} could not be finished`);
    }
  }
  for (let index = 0; index < 5 && Date.now() - started < budget; index += 1) {
    const [rejection] = await deps.store.claimRejections(options.environment, 1, options.companyId);
    if (!rejection) break;
    const result = await processRejection(rejection, cached);
    try {
      await deps.store.finishRejection(rejection, result);
      processed += 1;
    } catch {
      failed += 1;
      console.error(`MyInvois rejection ${rejection.id} could not be finished`);
    }
  }
  return { processed, failed };
}
