import { describe, expect, it } from "vitest";

import { roleHasPermission } from "@/lib/auth/permissions";

describe("permissions", () => {
  it("lets an accountant post and reverse journals", () => {
    expect(roleHasPermission("accountant", "journal.post")).toBe(true);
    expect(roleHasPermission("accountant", "journal.reverse")).toBe(true);
    expect(roleHasPermission("accountant", "period.close")).toBe(true);
    expect(roleHasPermission("accountant", "opening_balance.post")).toBe(true);
    expect(roleHasPermission("accountant", "period.reopen")).toBe(false);
  });

  it("stops a bookkeeper from posting", () => {
    expect(roleHasPermission("bookkeeper", "journal.draft")).toBe(true);
    expect(roleHasPermission("bookkeeper", "journal.post")).toBe(false);
    expect(roleHasPermission("bookkeeper", "period.reopen")).toBe(false);
  });

  it("stops a viewer from reading audit history", () => {
    expect(roleHasPermission("viewer", "audit.read")).toBe(false);
    expect(roleHasPermission("auditor", "audit.read")).toBe(true);
  });

  it("lets an owner reopen a closed period", () => {
    expect(roleHasPermission("owner", "period.reopen")).toBe(true);
    expect(roleHasPermission("accountant", "period.reopen")).toBe(false);
  });
});
