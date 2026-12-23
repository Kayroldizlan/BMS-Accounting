import { describe, expect, it } from "vitest";

import { realisedApFx } from "@/lib/ap/fx";
import { billCreateSchema, supplierCreateSchema } from "@/lib/ap/schemas";

describe("AP foreign exchange", () => {
  it("recognises a realised loss when the advance rate is higher", () => {
    expect(realisedApFx("4600.0000", "4500.0000")).toEqual({ loss: "100.0000", gain: "0.0000" });
  });

  it("recognises a realised gain when the bill rate is higher", () => {
    expect(realisedApFx("4500.0000", "4600.0000")).toEqual({ loss: "0.0000", gain: "100.0000" });
  });
});

describe("AP payload validation", () => {
  it("rejects a floating supplier credit limit", () => {
    const result = supplierCreateSchema.safeParse({
      companyId: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
      code: "S001",
      registeredName: "Supplier",
      creditLimit: "10.12345",
    });
    expect(result.success).toBe(false);
  });

  it("accepts a supplier bill with exact decimal strings", () => {
    const result = billCreateSchema.safeParse({
      companyId: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
      supplierId: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
      supplierInvoiceNumber: "INV-1",
      invoiceDate: "2026-12-10",
      receivedDate: "2026-12-11",
      dueDate: "2027-01-09",
      lines: [{
        description: "Service",
        quantity: "1",
        unitPrice: "1000.0000",
        expenseAccountId: "cccccccc-cccc-4ccc-8ccc-cccccccccccc",
      }],
    });
    expect(result.success).toBe(true);
  });
});
