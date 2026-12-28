import "server-only";

import { createHash } from "node:crypto";

import {
  MYINVOIS_HOSTS,
  MYINVOIS_PATHS,
  type MyInvoisEnvironment,
} from "@/lib/myinvois/config";

export type MyInvoisExchange = {
  environment: MyInvoisEnvironment;
  operation: string;
  requestMethod: string;
  requestUrl: string;
  requestHeaders: Record<string, string>;
  requestBody: unknown;
  responseStatus: number | null;
  responseHeaders: Record<string, string>;
  responseBody: unknown;
};

export type MyInvoisCredentials = { clientId: string; clientSecret: string };
export type MyInvoisResponse = { status: number; body: unknown; retryAfter?: number | null };

export class MyInvoisLoginError extends Error {
  constructor(
    public readonly status: number,
    public readonly retryAfter: number | null,
  ) {
    super(`MyInvois login failed with status ${status}`);
    this.name = "MyInvoisLoginError";
  }
}

export type ExchangeSink = (exchange: MyInvoisExchange) => Promise<void> | void;

type TokenCache = {
  accessToken: string;
  expiresAt: number;
};

const tokenCache = new Map<string, TokenCache>();
const REQUEST_TIMEOUT_MS = 30_000;

async function readBody(response: Response): Promise<unknown> {
  const text = await response.text();
  if (!text) return null;
  try {
    return JSON.parse(text) as unknown;
  } catch {
    return { raw: text.slice(0, 2000) };
  }
}

function retryAfterOf(response: Response): number | null {
  const raw = response.headers.get("retry-after");
  if (!raw) return null;
  const seconds = Number(raw);
  if (Number.isFinite(seconds)) return Math.max(0, Math.ceil(seconds));
  const at = Date.parse(raw);
  return Number.isFinite(at) ? Math.max(0, Math.ceil((at - Date.now()) / 1000)) : null;
}

function loggedHeaders(response: Response): Record<string, string> {
  const kept: Record<string, string> = {};
  for (const name of ["content-type", "retry-after", "correlationid"]) {
    const value = response.headers.get(name);
    if (value) kept[name] = value;
  }
  return kept;
}

function redactHeaders(headers: Record<string, string>): Record<string, string> {
  const redacted = { ...headers };
  if (redacted.Authorization) redacted.Authorization = "Bearer [redacted]";
  if (redacted.authorization) redacted.authorization = "Bearer [redacted]";
  return redacted;
}

function redactBody(body: unknown): unknown {
  if (!body || typeof body !== "object") return body;
  const copy = { ...(body as Record<string, unknown>) };
  if ("client_id" in copy) copy.client_id = "[redacted]";
  if ("client_secret" in copy) copy.client_secret = "[redacted]";
  if (Array.isArray(copy.documents)) {
    // The signed XML is stored once in myinvois_payloads.
    copy.documents = copy.documents.map((document: Record<string, unknown>) => ({
      format: document.format,
      documentHash: document.documentHash,
      codeNumber: document.codeNumber,
    }));
  }
  if ("access_token" in copy) copy.access_token = "[redacted]";
  return copy;
}

async function record(
  sink: ExchangeSink | undefined,
  exchange: MyInvoisExchange,
): Promise<void> {
  if (!sink) return;
  // A logging failure must not hide the outcome of a request that already reached LHDN.
  try {
    await sink({
    ...exchange,
    requestHeaders: redactHeaders(exchange.requestHeaders),
    requestBody: redactBody(exchange.requestBody),
    responseBody: redactBody(exchange.responseBody),
    });
  } catch {
    console.error(`MyInvois exchange log failed for ${exchange.operation}`);
  }
}

export class MyInvoisClient {
  constructor(
    private readonly environment: MyInvoisEnvironment,
    private readonly sink?: ExchangeSink,
    private readonly fetchImpl: typeof fetch = fetch,
    private readonly credentials?: MyInvoisCredentials,
  ) {}

  private cacheKey: string | null = null;

  private hosts() {
    return MYINVOIS_HOSTS[this.environment];
  }

  async login(): Promise<string> {
    const { clientId, clientSecret } = this.credentials ?? {};
    if (!clientId || !clientSecret) {
      throw new Error(`MyInvois ${this.environment} credentials are not configured`);
    }
    const cacheKey = `${this.environment}:${createHash("sha256").update(`${clientId}\0${clientSecret}`).digest("hex")}`;
    this.cacheKey = cacheKey;
    const cached = tokenCache.get(cacheKey);
    if (cached && cached.expiresAt > Date.now() + 60_000) {
      return cached.accessToken;
    }

    const url = `${this.hosts().identityBaseUrl}${MYINVOIS_PATHS.login}`;
    const body = new URLSearchParams({
      client_id: clientId,
      client_secret: clientSecret,
      grant_type: "client_credentials",
      scope: "InvoicingAPI",
    });

    const response = await this.send("login", "POST", url, {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body,
      signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
    });
    const payload = ((await readBody(response)) ?? {}) as {
      access_token?: string;
      expires_in?: number;
    };

    await record(this.sink, {
      environment: this.environment,
      operation: "login",
      requestMethod: "POST",
      requestUrl: url,
      requestHeaders: { "Content-Type": "application/x-www-form-urlencoded" },
      requestBody: {
        client_id: clientId,
        client_secret: clientSecret,
        grant_type: "client_credentials",
      },
      responseStatus: response.status,
      responseHeaders: loggedHeaders(response),
      responseBody: payload,
    });

    if (!response.ok || !payload.access_token) {
      throw new MyInvoisLoginError(response.status, retryAfterOf(response));
    }

    const expiresIn = payload.expires_in ?? 3600;
    tokenCache.set(cacheKey, {
      accessToken: payload.access_token,
      expiresAt: Date.now() + expiresIn * 1000,
    });
    return payload.access_token;
  }

  private async send(operation: string, method: string, url: string | URL, init: RequestInit): Promise<Response> {
    try {
      return await this.fetchImpl(url, { ...init, redirect: "error" });
    } catch (error) {
      await record(this.sink, {
        environment: this.environment,
        operation,
        requestMethod: method,
        requestUrl: url.toString(),
        requestHeaders: {},
        requestBody: null,
        responseStatus: null,
        responseHeaders: {},
        responseBody: { networkError: error instanceof Error ? error.name : "Error" },
      });
      throw error;
    }
  }

  private async authorized(
    operation: string,
    method: string,
    path: string,
    init?: { query?: Record<string, string>; body?: unknown },
  ): Promise<MyInvoisResponse> {
    const token = await this.login();
    const url = new URL(`${this.hosts().apiBaseUrl}${path}`);
    if (init?.query) {
      for (const [key, value] of Object.entries(init.query)) {
        url.searchParams.set(key, value);
      }
    }

    const headers: Record<string, string> = {
      Authorization: `Bearer ${token}`,
      Accept: "application/json",
    };
    if (init?.body !== undefined) {
      headers["Content-Type"] = "application/json";
    }

    const response = await this.send(operation, method, url, {
      method,
      headers,
      body: init?.body === undefined ? undefined : JSON.stringify(init.body),
      signal: AbortSignal.timeout(REQUEST_TIMEOUT_MS),
    });
    if (response.status === 401 && this.cacheKey) tokenCache.delete(this.cacheKey);
    const parsed = await readBody(response);

    await record(this.sink, {
      environment: this.environment,
      operation,
      requestMethod: method,
      requestUrl: url.toString(),
      requestHeaders: headers,
      requestBody: init?.body ?? init?.query ?? null,
      responseStatus: response.status,
      responseHeaders: loggedHeaders(response),
      responseBody: parsed,
    });

    return { status: response.status, body: parsed, retryAfter: retryAfterOf(response) };
  }

  validateTin(tin: string, idType: string, idValue: string) {
    return this.authorized("validate_tin", "GET", MYINVOIS_PATHS.validateTin(tin), {
      query: { idType, idValue },
    });
  }

  searchTin(query: {
    taxpayerName?: string;
    idType?: string;
    idValue?: string;
    fileType?: string;
  }) {
    const params: Record<string, string> = {};
    if (query.taxpayerName) params.taxpayerName = query.taxpayerName;
    if (query.idType) params.idType = query.idType;
    if (query.idValue) params.idValue = query.idValue;
    if (query.fileType) params.fileType = query.fileType;
    return this.authorized("search_tin", "GET", MYINVOIS_PATHS.searchTin, {
      query: params,
    });
  }

  submitDocuments(documents: unknown[]) {
    return this.authorized("submit_documents", "POST", MYINVOIS_PATHS.submitDocuments, {
      body: { documents },
    });
  }

  getSubmission(submissionUid: string, pageNo = 1, pageSize = 20) {
    return this.authorized(
      "get_submission",
      "GET",
      MYINVOIS_PATHS.getSubmission(submissionUid),
      { query: { pageNo: String(pageNo), pageSize: String(pageSize) } },
    );
  }

  getDocument(uuid: string) {
    return this.authorized("get_document", "GET", MYINVOIS_PATHS.getDocument(uuid));
  }

  getDocumentDetails(uuid: string) {
    return this.authorized(
      "get_document_details",
      "GET",
      MYINVOIS_PATHS.getDocumentDetails(uuid),
    );
  }

  searchDocuments(query: Record<string, string>) {
    return this.authorized("search_documents", "GET", MYINVOIS_PATHS.searchDocuments, { query });
  }

  cancelDocument(uuid: string, reason: string) {
    return this.authorized("cancel_document", "PUT", MYINVOIS_PATHS.documentState(uuid), {
      body: { status: "cancelled", reason },
    });
  }

  rejectDocument(uuid: string, reason: string) {
    return this.authorized("reject_document", "PUT", MYINVOIS_PATHS.documentState(uuid), {
      body: { status: "rejected", reason },
    });
  }
}

export function clearMyInvoisTokenCache(): void {
  tokenCache.clear();
}
