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

  it("lets an accountant post AR documents and stops a bookkeeper from posting", () => {
    expect(roleHasPermission("accountant", "ar.invoice.post")).toBe(true);
    expect(roleHasPermission("accountant", "ar.receipt.allocate")).toBe(true);
    expect(roleHasPermission("bookkeeper", "ar.invoice.create")).toBe(true);
    expect(roleHasPermission("bookkeeper", "ar.invoice.post")).toBe(false);
    expect(roleHasPermission("viewer", "ar.aging.read")).toBe(true);
    expect(roleHasPermission("viewer", "ar.invoice.post")).toBe(false);
    expect(roleHasPermission("owner", "ar.credit.override")).toBe(true);
    expect(roleHasPermission("accountant", "ar.credit.override")).toBe(false);
    expect(roleHasPermission("bookkeeper", "ar.order.create")).toBe(true);
  });
});
