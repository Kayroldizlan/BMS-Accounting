export type MyInvoisEnvironment = "sandbox" | "production";

export const MYINVOIS_HOSTS = {
  sandbox: {
    apiBaseUrl: "https://preprod-api.myinvois.hasil.gov.my",
    identityBaseUrl: "https://preprod-api.myinvois.hasil.gov.my",
    portalBaseUrl: "https://preprod.myinvois.hasil.gov.my",
  },
  production: {
    apiBaseUrl: "https://api.myinvois.hasil.gov.my",
    identityBaseUrl: "https://api.myinvois.hasil.gov.my",
    portalBaseUrl: "https://myinvois.hasil.gov.my",
  },
} as const;

export const MYINVOIS_PATHS = {
  login: "/connect/token",
  validateTin: (tin: string) => `/api/v1.0/taxpayer/validate/${encodeURIComponent(tin)}`,
  searchTin: "/api/v1.0/taxpayer/search/tin",
  submitDocuments: "/api/v1.0/documentsubmissions/",
  getSubmission: (submissionUid: string) =>
    `/api/v1.0/documentsubmissions/${encodeURIComponent(submissionUid)}`,
  getDocument: (uuid: string) => `/api/v1.0/documents/${encodeURIComponent(uuid)}/raw`,
  getDocumentDetails: (uuid: string) =>
    `/api/v1.0/documents/${encodeURIComponent(uuid)}/details`,
  searchDocuments: "/api/v1.0/documents/search",
  documentState: (uuid: string) =>
    `/api/v1.0/documents/state/${encodeURIComponent(uuid)}/state`,
} as const;

export type LhdnDocumentStatus = "Submitted" | "Valid" | "Invalid" | "Cancelled";

export type LocalEinvoiceStatus =
  | "not_submitted"
  | "submitted"
  | "valid"
  | "invalid"
  | "cancelled"
  | "rejection_requested";

export function mapLhdnStatus(status: string): LocalEinvoiceStatus {
  switch (status) {
    case "Submitted":
      return "submitted";
    case "Valid":
      return "valid";
    case "Invalid":
      return "invalid";
    case "Cancelled":
      return "cancelled";
    default:
      throw new Error(`Unrecognised LHDN document status: ${status}`);
  }
}

/** Accounting posting and LHDN validation are independent. Only Valid is confirmed. */
export function isConfirmedLhdnValidation(status: LocalEinvoiceStatus): boolean {
  return status === "valid";
}

export function nextRetryAt(attemptCount: number, now = new Date()): Date {
  const delaySeconds = Math.min(60 * 30, 2 ** Math.max(attemptCount, 0) * 15);
  return new Date(now.getTime() + delaySeconds * 1000);
}

export function retryDelaySeconds(attemptCount: number, retryAfter?: number | null): number {
  const backoff = Math.min(60 * 30, 2 ** Math.max(attemptCount, 0) * 15);
  return Math.max(backoff, retryAfter ?? 0);
}

export function myInvoisValidationUrl(environment: MyInvoisEnvironment, uuid: string, longId: string): string {
  return `${MYINVOIS_HOSTS[environment].portalBaseUrl}/${encodeURIComponent(uuid)}/share/${encodeURIComponent(longId)}`;
}

/** Live traffic to LHDN is off unless explicitly enabled; production needs a second switch. */
export function liveSubmissionEnabled(env: {
  MYINVOIS_ENVIRONMENT: MyInvoisEnvironment;
  MYINVOIS_LIVE_SUBMIT: string;
  MYINVOIS_ALLOW_PRODUCTION: string;
}): boolean {
  if (env.MYINVOIS_LIVE_SUBMIT !== "true") return false;
  return env.MYINVOIS_ENVIRONMENT === "sandbox" || env.MYINVOIS_ALLOW_PRODUCTION === "true";
}
