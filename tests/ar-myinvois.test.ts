import { describe, expect, it } from "vitest";

import {
  buildSubmissionEnvelope,
  mapArDocumentToMyInvois,
  MYINVOIS_TYPE_CODES,
  validateArMyInvoisDocument,
  type ArMappedDocument,
} from "@/lib/myinvois/ar-mapping";

const document: ArMappedDocument = {
  sourceType: "sales_invoice",
  codeNumber: "INV-000001",
  issueDate: "2026-12-10",
  issueTime: "01:02:03Z",
  currency: "MYR",
  exchangeRate: "1",
  subtotal: "1000.0000",
  taxTotal: "60.0000",
  total: "1060.0000",
  supplier: {
    name: "Phase Two A",
    tin: "C20000000001",
    registrationNo: "202001002001",
    registrationScheme: "BRN",
    sstNo: "NA",
    email: "supplier@example.test",
    phone: "+60311112222",
    addressLine1: "Lot 1",
    city: "Kuala Lumpur",
    state: "14",
    postcode: "50000",
    country: "MYS",
    msic: "62010",
    activity: "Computer programming",
  },
  buyer: {
    name: "Acme Sdn Bhd",
    tin: "C11111111111",
    registrationNo: "202001001111",
    registrationScheme: "BRN",
    sstNo: null,
    email: "acme@example.test",
    phone: "+60312345678",
    addressLine1: "Lot 2",
    city: "Petaling Jaya",
    state: "10",
    postcode: "46000",
    country: "MYS",
  },
  lines: [
    {
      description: "Consulting",
      quantity: "1.0000",
      unitPrice: "1000.0000",
      lineNet: "1000.0000",
      taxAmount: "60.0000",
      taxRate: "0.06",
      classificationCode: "022",
    },
  ],
};

describe("AR MyInvois mapping", () => {
  it("maps a posted invoice to the official invoice type code", () => {
    const mapped = mapArDocumentToMyInvois(document);
    const invoice = mapped.Invoice[0] as { InvoiceTypeCode: Array<{ _: string; listVersionID: string }> };
    expect(MYINVOIS_TYPE_CODES.sales_invoice).toBe("01");
    expect(invoice.InvoiceTypeCode[0]?._).toBe("01");
    expect(invoice.InvoiceTypeCode[0]?.listVersionID).toBe("1.1");
  });

  it("requires the buyer TIN before mapping", () => {
    expect(() =>
      validateArMyInvoisDocument({
        ...document,
        buyer: { ...document.buyer, tin: null },
      }),
    ).toThrow(/Buyer TIN/);
  });

  it("builds a sandbox submission envelope without enabling live submit", () => {
    const mapped = mapArDocumentToMyInvois(document);
    const envelope = buildSubmissionEnvelope(document.codeNumber, mapped);
    expect(envelope.liveSubmit).toBe(false);
    expect(envelope.signatureRequired).toBe(true);
    expect(envelope.documents[0]?.format).toBe("JSON");
    expect(envelope.documents[0]?.codeNumber).toBe("INV-000001");
    expect(envelope.documents[0]?.documentHash).toHaveLength(64);
  });

  it("maps credit and debit notes to official type codes", () => {
    expect(MYINVOIS_TYPE_CODES.sales_credit_note).toBe("02");
    expect(MYINVOIS_TYPE_CODES.sales_debit_note).toBe("03");
  });
});
