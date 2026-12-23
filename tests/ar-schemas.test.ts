import { describe, expect, it } from "vitest";

import { customerCreateSchema, invoiceCreateSchema } from "@/lib/ar/schemas";

describe("AR payload validation", () => {
  it("rejects a floating customer credit limit", () => {
    const result = customerCreateSchema.safeParse({
      companyId: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
      code: "C001",
      name: "Acme",
      customerType: "business",
      creditLimit: "10.12345",
    });
    expect(result.success).toBe(false);
  });

  it("accepts an invoice with exact decimal strings", () => {
    const result = invoiceCreateSchema.safeParse({
      companyId: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa",
      customerId: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb",
      invoiceDate: "2026-12-10",
      dueDate: "2027-01-09",
      lines: [{ description: "Service", quantity: "1", unitPrice: "1000.0000" }],
    });
    expect(result.success).toBe(true);
  });
});
