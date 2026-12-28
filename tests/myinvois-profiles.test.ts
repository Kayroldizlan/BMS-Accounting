import { afterEach, describe, expect, it, vi } from "vitest";

import { clearMyInvoisTokenCache, MyInvoisClient, type MyInvoisExchange } from "@/lib/myinvois/client";
import {
  COMPANY_PROFILE_FIELDS,
  CUSTOMER_PROFILE_FIELDS,
  companyProfileGaps,
  derivedTaxPercent,
  readProfile,
  taxPercent,
} from "@/lib/myinvois/readiness";

function form(values: Record<string, string>) {
  return { get: (name: string) => values[name] ?? null };
}

describe("MyInvois profiles", () => {
  it("reads only the allowed profile fields", () => {
    const profile = readProfile(form({ tin: " C1 ", state: "14", msic: "47111" }), CUSTOMER_PROFILE_FIELDS);
    expect(profile.tin).toBe("C1");
    expect(profile.phone).toBe("");
    expect(profile.msic).toBeUndefined();
  });

  it("rejects malformed codes", () => {
    expect(() => readProfile(form({ msic: "12" }), COMPANY_PROFILE_FIELDS)).toThrow(/MSIC/);
    expect(() => readProfile(form({ classification: "ab1" }), COMPANY_PROFILE_FIELDS)).toThrow(/klasifikasi/);
    expect(() => readProfile(form({ state: "18" }), COMPANY_PROFILE_FIELDS)).toThrow(/negeri/);
    expect(() => readProfile(form({ tin: "x".repeat(21) }), COMPANY_PROFILE_FIELDS)).toThrow(/panjang/);
  });

  it("reports the extra company fields the mapper needs", () => {
    expect(
      companyProfileGaps({ tin: "T", registrationNo: "R", msic: "47111", phone: "1", activity: "", address: null, city: "KL", classification: null }),
    ).toEqual(["Aktiviti perniagaan", "Alamat syarikat", "Kod klasifikasi lalai"]);
  });

  it("converts stored tax fractions to percentages", () => {
    expect(taxPercent("0.080000")).toBe("8");
    expect(taxPercent(null)).toBe("0");
    expect(derivedTaxPercent("100.0000", "6.0000")).toBe("6");
    expect(derivedTaxPercent("0", "0")).toBe("0");
  });
});

describe("MyInvois client", () => {
  afterEach(() => {
    vi.unstubAllEnvs();
    clearMyInvoisTokenCache();
  });

  it("records non-JSON failures and redacts secrets", async () => {
    vi.stubEnv("MYINVOIS_SANDBOX_CLIENT_ID", "test-id");
    vi.stubEnv("MYINVOIS_SANDBOX_CLIENT_SECRET", "test-secret");
    const exchanges: MyInvoisExchange[] = [];
    const fetchImpl = vi.fn(async (url: string | URL | Request, init?: RequestInit) => {
      expect(init?.signal).toBeInstanceOf(AbortSignal);
      return String(url).includes("token")
        ? new Response(JSON.stringify({ access_token: "tok", expires_in: 3600 }), { status: 200 })
        : new Response("gateway down", { status: 502 });
    }) as unknown as typeof fetch;
    const client = new MyInvoisClient("sandbox", (exchange) => void exchanges.push(exchange), fetchImpl);
    const result = await client.getDocument("abc");
    expect(result).toEqual({ status: 502, body: { raw: "gateway down" } });
    expect(exchanges).toHaveLength(2);
    expect(JSON.stringify(exchanges)).not.toContain("test-secret");
    expect(JSON.stringify(exchanges)).not.toContain('"tok"');
  });
});
