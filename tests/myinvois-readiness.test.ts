import { describe, expect, it } from "vitest";

import {
  buyerProfileIncomplete,
  cancellationWindowOpen,
  companyProfileGaps,
  credentialConfigured,
} from "@/lib/myinvois/readiness";

describe("MyInvois readiness", () => {
  it("keeps cancellation inside the official 72-hour window", () => {
    const validatedAt = new Date("2026-12-28T00:00:00Z");
    expect(cancellationWindowOpen(validatedAt, new Date("2026-12-30T23:59:00Z"))).toBe(true);
    expect(cancellationWindowOpen(validatedAt, new Date("2026-12-31T00:00:01Z"))).toBe(false);
  });

  it("reports missing company identity without inventing values", () => {
    expect(companyProfileGaps({ tin: null, registrationNo: "", msic: null, phone: null })).toEqual([
      "TIN syarikat",
      "Nombor pendaftaran syarikat",
      "Kod MSIC",
      "Telefon pembekal",
    ]);
  });

  it("requires the buyer fields the mapper requires", () => {
    expect(buyerProfileIncomplete({ tin: "T", registration_no: "R", phone: "P" })).toBe(false);
    expect(buyerProfileIncomplete({ tin: "T", registration_no: "R", phone: " " })).toBe(true);
  });

  it("treats credentials as configured only when both values exist", () => {
    expect(credentialConfigured("", "secret")).toBe(false);
    expect(credentialConfigured("id", "secret")).toBe(true);
  });
});
