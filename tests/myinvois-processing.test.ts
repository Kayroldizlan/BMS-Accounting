import { createHash, createVerify, generateKeyPairSync, X509Certificate } from "node:crypto";
import { readFileSync } from "node:fs";
import path from "node:path";

import { beforeEach, describe, expect, it, vi } from "vitest";

import { clearMyInvoisTokenCache, MyInvoisClient, type MyInvoisExchange, type MyInvoisResponse } from "@/lib/myinvois/client";
import { liveSubmissionEnabled, myInvoisValidationUrl, retryDelaySeconds } from "@/lib/myinvois/config";
import { cronAuthorized } from "@/lib/myinvois/cron";
import {
  issuerNameOf,
  loadSigner,
  propertiesDigest,
  rsaSigner,
  serialNumberOf,
  signMyInvoisXml,
  submissionDocument,
  verifyMyInvoisXml,
} from "@/lib/myinvois/signature";
import {
  describeMyInvoisError,
  MyInvoisSetupError,
  processJob,
  processRejection,
  runMyInvoisWorker,
  type JobResult,
  type MyInvoisApi,
  type MyInvoisJob,
  type MyInvoisRejection,
  type MyInvoisStore,
  type WorkerDeps,
} from "@/lib/myinvois/worker";
import { buildMyInvoisXml, MyInvoisDocumentError, serializeXml, type MyInvoisSourceDocument } from "@/lib/myinvois/xml";

const fixture = (name: string) => readFileSync(path.join(__dirname, "fixtures", name), "utf8");
const sampleCert = new X509Certificate(Buffer.from(fixture("myinvois-sample-cert.txt").trim(), "base64"));
const sha = (value: string | Buffer) => createHash("sha256").update(value).digest("base64");

// An ephemeral RSA key stands in for the signing key. No certificate is fabricated.
const keys = generateKeyPairSync("rsa", { modulusLength: 2048 });
const signer = {
  certificateDer: Buffer.from("mock-certificate-bytes"),
  issuerName: "CN=Mock Issuer, C=MY",
  serialNumber: "42",
  sign: rsaSigner(keys.privateKey),
  tin: "C20000000001",
  registrationNo: "202001002001",
};

const source = (): MyInvoisSourceDocument => ({
  source_type: "sales_invoice",
  number: "INV-000001",
  currency: "MYR",
  exchange_rate: "1.00000000",
  price_mode: "exclusive",
  subtotal: "150.0000",
  tax_total: "8.0000",
  total: "158.0000",
  supplier: {
    name: "Supplier & Co",
    tin: "C20000000001",
    registration_no: "202001002001",
    scheme: "BRN",
    sst_no: null,
    email: "s@example.test",
    phone: "+60 3-1111 2222",
    address: "Lot 1",
    city: "Kuala Lumpur",
    state: "14",
    postcode: "50000",
    country: "MYS",
    msic: "62010",
    activity: 'Software "dev"',
  },
  buyer: {
    name: "Buyer",
    tin: "C11111111111",
    registration_no: "202001001111",
    scheme: "BRN",
    phone: "0123456789",
    address: "2 Road",
    city: "Ipoh",
    state: "08",
    postcode: "30000",
    country: "MYS",
  },
  lines: [
    { description: "Work <A>", quantity: "2.0000", unit_price: "60.0000", net: "100.0000", tax: "8.0000", tax_rate: "0.080000", tax_type: "02", classification: "022" },
    { description: "Item", quantity: "1.0000", unit_price: "50.0000", net: "50.0000", tax: "0.0000", tax_rate: "0.000000", classification: "022" },
  ],
});
const issued = new Date("2026-12-28T05:00:00Z");

describe("MyInvois XML", () => {
  it("builds canonical UBL 1.1 with consistent totals", () => {
    const xml = serializeXml(buildMyInvoisXml(source(), issued));
    expect(xml.startsWith('<Invoice xmlns="urn:oasis:names:specification:ubl:schema:xsd:Invoice-2" xmlns:cac=')).toBe(true);
    expect(xml).not.toMatch(/>\s+</);
    expect(xml).toContain("<cbc:IssueDate>2026-12-28</cbc:IssueDate><cbc:IssueTime>05:00:00Z</cbc:IssueTime>");
    expect(xml).toContain('<cbc:InvoiceTypeCode listVersionID="1.1">01</cbc:InvoiceTypeCode>');
    expect(xml).toContain("Supplier &amp; Co");
    expect(xml).toContain("Work &lt;A&gt;");
    expect(xml).toContain('name="Software &quot;dev&quot;"');
    expect(xml).toContain("<cbc:Telephone>+60311112222</cbc:Telephone>");
    expect(xml).toContain('<cbc:IdentificationCode listAgencyID="6" listID="ISO3166-1">MYS</cbc:IdentificationCode>');
    expect(xml).toContain('<cac:ItemPriceExtension><cbc:Amount currencyID="MYR">120.00</cbc:Amount></cac:ItemPriceExtension>');
    expect(xml).toContain('<cbc:AllowanceChargeReason>Discount</cbc:AllowanceChargeReason><cbc:Amount currencyID="MYR">20.00</cbc:Amount>');
    expect(xml).toContain("<cbc:Percent>8.00</cbc:Percent>");
    expect(xml).toContain('<cac:LegalMonetaryTotal><cbc:LineExtensionAmount currencyID="MYR">150.00</cbc:LineExtensionAmount>');
    expect(xml).toContain('<cbc:PayableAmount currencyID="MYR">158.00</cbc:PayableAmount>');
  });

  it("handles inclusive prices, foreign currency, and credit notes", () => {
    const doc = source();
    doc.price_mode = "inclusive";
    doc.currency = "USD";
    doc.exchange_rate = "4.50000000";
    doc.lines = [{ description: "Inc", quantity: "1", unit_price: "108", net: "100", tax: "8", tax_rate: "0.08", tax_type: "02", classification: "022" }];
    doc.subtotal = "100";
    doc.total = "108";
    const xml = serializeXml(buildMyInvoisXml(doc, issued));
    expect(xml).toContain('<cbc:PriceAmount currencyID="USD">100.00</cbc:PriceAmount>');
    expect(xml).toContain("<cbc:CalculationRate>4.5</cbc:CalculationRate>");
    expect(xml).toContain("<cbc:TaxCurrencyCode>USD</cbc:TaxCurrencyCode>");

    const note = { ...source(), source_type: "sales_credit_note" as const, original_number: "INV-1", original_uuid: "ABCDEFGHIJ1234" };
    expect(serializeXml(buildMyInvoisXml(note, issued))).toContain(
      "<cac:InvoiceDocumentReference><cbc:ID>INV-1</cbc:ID><cbc:UUID>ABCDEFGHIJ1234</cbc:UUID></cac:InvoiceDocumentReference>",
    );
  });

  it("reports every missing or invalid field", () => {
    const doc = source();
    doc.buyer.tin = null;
    doc.supplier.state = "Kuala Lumpur";
    doc.lines[0]!.tax_type = null;
    doc.total = "1";
    try {
      buildMyInvoisXml(doc, issued);
      expect.unreachable();
    } catch (error) {
      expect(error).toBeInstanceOf(MyInvoisDocumentError);
      expect((error as MyInvoisDocumentError).problems).toEqual(
        expect.arrayContaining([
          "Buyer TIN is required",
          "Supplier state exceeds 2 characters",
          "Line 1 MyInvois tax type is required",
          "Document totals do not match the lines",
        ]),
      );
    }
  });
});

describe("MyInvois signature", () => {
  it("reproduces the official signed sample", () => {
    const unsigned = fixture("myinvois-sample-unsigned.xml");
    expect(sha(unsigned)).toBe("fRaWJINS9sB9aSl/MhCjMsdVMFpLwnxstpPhJkJwkU4=");
    const signature = Buffer.from(fixture("myinvois-sample-signature.txt").trim(), "base64");
    expect(createVerify("RSA-SHA256").update(unsigned, "utf8").verify(sampleCert.publicKey, signature)).toBe(true);
    expect(issuerNameOf(sampleCert)).toBe("CN=Trial LHDNM Sub CA V1, OU=Terms of use at http://www.posdigicert.com.my, O=LHDNM, C=MY");
    expect(serialNumberOf(sampleCert)).toBe("162880276254639189035871514749820882117");
    const certDigest = sha(sampleCert.raw);
    expect(certDigest).toBe("KKBSTyiPKGkGl1AFqcPziKCEIDYGtnYUTQN4ukO7G40=");
    expect(
      propertiesDigest({ signingTime: "2024-07-23T16:31:06Z", certDigest, issuerName: issuerNameOf(sampleCert), serialNumber: serialNumberOf(sampleCert) }),
    ).toBe("Tc9oNX8EuNQohWVDZeaPOHmeBU5tuwVdwIRyfltnTPw=");
  });

  it("embeds a verifiable signature and detects tampering", () => {
    const root = buildMyInvoisXml(source(), issued);
    const xml = signMyInvoisXml(root, signer, issued);
    expect(xml).toContain(`<ds:DigestValue>${sha(serializeXml(root))}</ds:DigestValue>`);
    expect(xml).toMatch(/<\/cac:Signature><cac:AccountingSupplierParty>/);
    expect(verifyMyInvoisXml(xml, keys.publicKey)).toBe(true);
    expect(verifyMyInvoisXml(xml.replace("158.00", "159.00"), keys.publicKey)).toBe(false);
    const envelope = submissionDocument("INV-000001", xml);
    expect(envelope.format).toBe("XML");
    expect(Buffer.from(envelope.document, "base64").toString("utf8")).toBe(xml);
    expect(envelope.documentHash).toBe(createHash("sha256").update(xml).digest("hex"));
    expect(() => submissionDocument("x", "a".repeat(300 * 1024 + 1))).toThrow(/300 KB/);
  });

  it("rejects unusable signing material without echoing it", () => {
    const key = keys.privateKey.export({ type: "pkcs8", format: "pem" }).toString();
    expect(() => loadSigner("not a cert", key)).toThrow("not a valid PEM certificate");
    expect(() => loadSigner(sampleCert.toString(), "secret-value")).toThrow("not a valid unencrypted PEM key");
    expect(() => loadSigner(sampleCert.toString(), key)).toThrow("does not match the certificate");
  });
});

const response = (status: number, body: unknown = {}, retryAfter: number | null = null): MyInvoisResponse => ({ status, body, retryAfter });

function job(overrides: Partial<MyInvoisJob> = {}): MyInvoisJob {
  return {
    id: "job-1",
    company_id: "company-1",
    source_type: "sales_invoice",
    source_id: "inv-1",
    environment: "sandbox",
    status: "queued",
    pending_action: "submit",
    lease_token: "lease",
    retry_count: 0,
    code_number: null,
    issued_at: null,
    dispatched_at: null,
    submission_uid: null,
    lhdn_uuid: null,
    action_reason: null,
    ...overrides,
  };
}

function harness() {
  let stored: string | null = null;
  const events: string[] = [];
  const finished: JobResult[] = [];
  const queue: MyInvoisJob[] = [];
  const rejections: MyInvoisRejection[] = [];
  const api = {
    login: vi.fn(async () => "token"),
    submitDocuments: vi.fn(async (): Promise<MyInvoisResponse> => {
      events.push("send");
      return response(202, { submissionUID: "SUB1", acceptedDocuments: [{ uuid: "UUID0000000001", invoiceCodeNumber: "INV-000001" }], rejectedDocuments: [] });
    }),
    getSubmission: vi.fn(async (): Promise<MyInvoisResponse> =>
      response(200, { overallStatus: "valid", documentSummary: [{ uuid: "UUID0000000001", submissionUid: "SUB1", longId: "LONG", internalId: "INV-000001", status: "Valid", dateTimeValidated: "2026-12-28T05:00:05Z" }] }),
    ),
    getDocumentDetails: vi.fn(async (): Promise<MyInvoisResponse> => response(200, {})),
    searchDocuments: vi.fn(async (): Promise<MyInvoisResponse> => response(200, { result: [], metadata: { totalPages: 1 } })),
    cancelDocument: vi.fn(async (): Promise<MyInvoisResponse> => response(200, { uuid: "UUID0000000001", status: "Cancelled" })),
    rejectDocument: vi.fn(async (): Promise<MyInvoisResponse> => response(200, { uuid: "RECV0000000001", status: "Requested for Rejection" })),
  };
  const store: MyInvoisStore = {
    claimJobs: async () => queue.splice(0, 1),
    payload: async () => stored,
    source: async () => source(),
    beginDispatch: async (_job, payload) => {
      events.push("persist");
      if (payload) stored = payload.xml;
    },
    discardPayload: async () => {
      stored = null;
    },
    finishJob: async (_job, result) => {
      finished.push(result);
    },
    claimRejections: async () => rejections.splice(0, 1),
    finishRejection: async () => undefined,
  };
  const deps: WorkerDeps = {
    store,
    connect: async () => ({ api: api as unknown as MyInvoisApi, signer }),
    now: () => issued,
    sleep: async () => undefined,
  };
  return { api, deps, events, finished, queue, rejections, stored: () => stored };
}

describe("MyInvois worker", () => {
  let h: ReturnType<typeof harness>;
  beforeEach(() => {
    h = harness();
  });

  it("persists the signed payload before sending", async () => {
    const result = await processJob(job(), h.deps);
    expect(h.events).toEqual(["persist", "send"]);
    expect(result).toMatchObject({ status: "submitted", next_action: "poll", submission_uid: "SUB1", uuid: "UUID0000000001" });
    expect(verifyMyInvoisXml(h.stored()!, keys.publicKey)).toBe(true);
  });

  it("keeps the payload after a timeout and resends identical bytes", async () => {
    h.api.submitDocuments.mockRejectedValueOnce(new TypeError("fetch failed"));
    const first = await processJob(job(), h.deps);
    expect(first).toMatchObject({ next_action: "submit", retry: true });
    expect(first.clear_dispatch).toBeUndefined();
    const xml = h.stored()!;
    const retry = job({ code_number: "INV-000001", issued_at: issued.toISOString(), dispatched_at: issued.toISOString(), retry_count: 1 });
    await processJob(retry, h.deps);
    expect(h.api.searchDocuments).toHaveBeenCalledOnce();
    const sent = (h.api.submitDocuments.mock.calls[1] as unknown as [Array<{ document: string }>])[0][0]!;
    expect(Buffer.from(sent.document, "base64").toString()).toBe(xml);
  });

  it("adopts a document found after an uncertain dispatch", async () => {
    await processJob(job(), h.deps);
    h.api.submitDocuments.mockClear();
    h.api.searchDocuments.mockResolvedValueOnce(
      response(200, { result: [{ uuid: "U2", submissionUid: "S2", longId: "L2", internalId: "INV-000001", status: "Valid", dateTimeIssued: "2026-12-28T05:00:00Z" }] }),
    );
    const result = await processJob(job({ code_number: "INV-000001", issued_at: issued.toISOString(), dispatched_at: issued.toISOString() }), h.deps);
    expect(result).toMatchObject({ status: "valid", uuid: "U2", submission_uid: "S2", long_id: "L2" });
    expect(h.api.submitDocuments).not.toHaveBeenCalled();
  });

  it("honours Retry-After and stops after repeated failures", async () => {
    h.api.submitDocuments.mockResolvedValueOnce(response(422, { error: { errorCode: "DuplicateSubmission" } }, 300));
    expect(await processJob(job(), h.deps)).toMatchObject({ next_action: "submit", delay_seconds: 300, retry: true });
    h.api.submitDocuments.mockResolvedValueOnce(response(503));
    expect(await processJob(job({ retry_count: 7 }), h.deps)).toMatchObject({ status: "failed", next_action: null });
  });

  it("records rejections and clears rejected payloads", async () => {
    h.api.submitDocuments.mockResolvedValueOnce(
      response(202, { submissionUID: null, acceptedDocuments: [], rejectedDocuments: [{ invoiceCodeNumber: "INV-000001", error: { errorCode: "CF1", error: "Bad" } }] }),
    );
    expect(await processJob(job(), h.deps)).toMatchObject({ status: "invalid", error: "CF1: Bad" });
    h.api.submitDocuments.mockResolvedValueOnce(response(403, { error: { code: "IncorrectSubmitter", message: "No" } }));
    expect(await processJob(job(), h.deps)).toMatchObject({ status: "failed", clear_dispatch: true, error: "IncorrectSubmitter: No" });
  });

  it("fails without sending when setup or data is wrong", async () => {
    const missing: WorkerDeps = { ...h.deps, connect: async () => { throw new MyInvoisSetupError("not configured"); } };
    expect(await processJob(job(), missing)).toMatchObject({ status: "failed", error: "not configured" });
    const other: WorkerDeps = { ...h.deps, connect: async () => ({ api: h.api as unknown as MyInvoisApi, signer: { ...signer, tin: "C999" } }) };
    expect((await processJob(job(), other)).error).toContain("TIN does not match");
    expect(h.api.submitDocuments).not.toHaveBeenCalled();
  });

  it("polls the submission and reads details only for invalid documents", async () => {
    const pending = job({ status: "submitted", pending_action: "poll", submission_uid: "SUB1", lhdn_uuid: "UUID0000000001" });
    h.api.getSubmission.mockResolvedValueOnce(response(200, { documentSummary: [{ uuid: "UUID0000000001", status: "Submitted" }] }));
    expect(await processJob(pending, h.deps)).toMatchObject({ status: "valid", long_id: "LONG", validated_at: "2026-12-28T05:00:05.000Z" });
    expect(h.api.getSubmission).toHaveBeenCalledTimes(2);
    expect(h.api.getDocumentDetails).not.toHaveBeenCalled();

    h.api.getSubmission.mockResolvedValueOnce(response(200, { documentSummary: [{ uuid: "UUID0000000001", status: "Invalid" }] }));
    h.api.getDocumentDetails.mockResolvedValueOnce(
      response(200, { validationResults: { validationSteps: [{ name: "Step04", status: "Invalid", error: { errorCode: "Error04", innerError: [{ errorCode: "CV317", errorMS: "Kod negeri" }] } }] } }),
    );
    expect(await processJob(pending, h.deps)).toMatchObject({ status: "invalid", error: "Error04; CV317: Kod negeri" });

    h.api.getSubmission.mockResolvedValue(response(200, { documentSummary: [{ uuid: "UUID0000000001", status: "Submitted" }] }));
    expect(await processJob(pending, h.deps)).toMatchObject({ status: "submitted", next_action: "poll", retry: true });
  });

  it("cancels and recovers an already cancelled document", async () => {
    const valid = job({ status: "valid", pending_action: "cancel", submission_uid: "SUB1", lhdn_uuid: "UUID0000000001", action_reason: "Wrong" });
    expect(await processJob(valid, h.deps)).toMatchObject({ status: "cancelled", status_reason: "Wrong" });
    h.api.cancelDocument.mockResolvedValueOnce(response(400, { error: { errorCode: "IncorrectState" } }));
    h.api.getSubmission.mockResolvedValueOnce(response(200, { documentSummary: [{ uuid: "UUID0000000001", status: "Cancelled" }] }));
    expect(await processJob(valid, h.deps)).toMatchObject({ status: "cancelled" });
    h.api.cancelDocument.mockResolvedValueOnce(response(400, { error: { errorCode: "OperationPeriodOver", error: "Too late" } }));
    const late = await processJob(valid, h.deps);
    expect(late.status).toBeUndefined();
    expect(late.error).toBe("OperationPeriodOver: Too late");
  });

  it("rejects only received documents", async () => {
    const rejection: MyInvoisRejection = { id: "r", company_id: "company-1", lhdn_uuid: "RECV0000000001", reason: "Wrong", lease_token: "l", retry_count: 0 };
    expect((await processRejection(rejection, h.deps)).status).toBe("failed");
    expect(h.api.rejectDocument).not.toHaveBeenCalled();
    h.api.searchDocuments.mockResolvedValueOnce(response(200, { result: [{ uuid: "RECV0000000001", internalId: "S-1", issuerName: "Vendor", status: "Valid" }] }));
    expect(await processRejection(rejection, h.deps)).toMatchObject({ status: "requested", issuer_name: "Vendor", internal_id: "S-1" });
    expect(h.api.searchDocuments).toHaveBeenLastCalledWith(expect.objectContaining({ invoiceDirection: "Received" }));
    h.api.searchDocuments.mockResolvedValueOnce(response(200, { result: [{ uuid: "RECV0000000001", status: "Valid", rejectRequestDateTime: "2026-12-28T04:00:00Z" }] }));
    expect((await processRejection({ ...rejection, retry_count: 1 }, h.deps)).status).toBe("requested");
    expect(h.api.rejectDocument).toHaveBeenCalledOnce();
  });

  it("drains the queue within its limit", async () => {
    h.queue.push(job(), job({ id: "job-2" }), job({ id: "job-3" }));
    expect(await runMyInvoisWorker(h.deps, { environment: "sandbox", limit: 2 })).toEqual({ processed: 2, failed: 0 });
    expect(h.finished).toHaveLength(2);
  });
});

describe("MyInvois client and switches", () => {
  it("logs exchanges without credentials or document bodies", async () => {
    clearMyInvoisTokenCache();
    const log: MyInvoisExchange[] = [];
    const fetchImpl = vi.fn(async (input: string | URL | Request) => {
      const url = String(input);
      expect(url.startsWith("https://preprod-api.myinvois.hasil.gov.my/")).toBe(true);
      if (url.endsWith("/connect/token")) return Response.json({ access_token: "tok-123", expires_in: 3600 });
      return Response.json({ error: { errorCode: "TooManyRequests" } }, { status: 429, headers: { "retry-after": "12", "set-cookie": "x=1" } });
    }) as unknown as typeof fetch;
    const client = new MyInvoisClient("sandbox", (exchange) => void log.push(exchange), fetchImpl, { clientId: "client-abc", clientSecret: "secret-xyz" });
    const result = await client.submitDocuments([{ format: "XML", document: "Qk9EWQ==", documentHash: "h", codeNumber: "1" }]);
    expect(result).toMatchObject({ status: 429, retryAfter: 12 });
    const text = JSON.stringify(log);
    for (const secret of ["client-abc", "secret-xyz", "tok-123", "Qk9EWQ==", "set-cookie"]) expect(text).not.toContain(secret);
    expect(log.map((entry) => entry.operation)).toEqual(["login", "submit_documents"]);
  });

  it("keeps live submission off by default", () => {
    expect(liveSubmissionEnabled({ MYINVOIS_ENVIRONMENT: "sandbox", MYINVOIS_LIVE_SUBMIT: "false", MYINVOIS_ALLOW_PRODUCTION: "false" })).toBe(false);
    expect(liveSubmissionEnabled({ MYINVOIS_ENVIRONMENT: "sandbox", MYINVOIS_LIVE_SUBMIT: "true", MYINVOIS_ALLOW_PRODUCTION: "false" })).toBe(true);
    expect(liveSubmissionEnabled({ MYINVOIS_ENVIRONMENT: "production", MYINVOIS_LIVE_SUBMIT: "true", MYINVOIS_ALLOW_PRODUCTION: "false" })).toBe(false);
    expect(myInvoisValidationUrl("sandbox", "U", "L")).toBe("https://preprod.myinvois.hasil.gov.my/U/share/L");
    expect(retryDelaySeconds(0, 90)).toBe(90);
    expect(describeMyInvoisError(null, "fallback")).toBe("fallback");
  });

  it("protects the scheduled worker", () => {
    const secret = "0123456789abcdef";
    expect(cronAuthorized(`Bearer ${secret}`, secret)).toBe(true);
    expect(cronAuthorized("Bearer nope", secret)).toBe(false);
    expect(cronAuthorized(null, secret)).toBe(false);
    expect(cronAuthorized("Bearer short", "short")).toBe(false);
  });
});
