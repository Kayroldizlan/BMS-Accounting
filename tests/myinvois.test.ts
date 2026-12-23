import { describe, expect, it } from "vitest";

import { assertNoPublicSecrets, readServerEnv } from "@/lib/env";
import {
  isConfirmedLhdnValidation,
  mapLhdnStatus,
  MYINVOIS_HOSTS,
  nextRetryAt,
} from "@/lib/myinvois/config";

describe("MyInvois architecture", () => {
  it("keeps sandbox and production hosts separate", () => {
    expect(MYINVOIS_HOSTS.sandbox.apiBaseUrl).toContain("preprod-api.myinvois.hasil.gov.my");
    expect(MYINVOIS_HOSTS.production.apiBaseUrl).toBe("https://api.myinvois.hasil.gov.my");
  });

  it("does not treat a submitted document as validated", () => {
    expect(mapLhdnStatus("Submitted")).toBe("submitted");
    expect(isConfirmedLhdnValidation("submitted")).toBe(false);
    expect(isConfirmedLhdnValidation("valid")).toBe(true);
  });

  it("backs off retries", () => {
    const now = new Date("2026-12-23T00:00:00Z");
    expect(nextRetryAt(0, now).getTime()).toBeGreaterThan(now.getTime());
    expect(nextRetryAt(3, now).getTime()).toBeGreaterThan(nextRetryAt(1, now).getTime());
  });

  it("rejects browser-exposed secrets", () => {
    expect(() =>
      assertNoPublicSecrets({ NEXT_PUBLIC_MYINVOIS_CLIENT_SECRET: "secret" }),
    ).toThrow(/must not be exposed/);
  });

  it("defaults the integration environment to sandbox", () => {
    expect(readServerEnv({}).MYINVOIS_ENVIRONMENT).toBe("sandbox");
  });
});
