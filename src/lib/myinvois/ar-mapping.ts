import { createHash } from "node:crypto";

/**
 * Maps posted AR documents onto the official MyInvois UBL JSON shape.
 * Field names follow https://sdk.myinvois.hasil.gov.my/documents/invoice-v1-1/
 * and the Invoice 1.1 sample. This module does not submit documents.
 */

export const MYINVOIS_TYPE_CODES = {
  sales_invoice: "01",
  sales_credit_note: "02",
  sales_debit_note: "03",
} as const;

export type ArMyInvoisSource = keyof typeof MYINVOIS_TYPE_CODES;

export type ArParty = {
  name: string;
  tin: string | null;
  registrationNo: string | null;
  registrationScheme: "BRN" | "NRIC" | "PASSPORT" | "ARMY";
  sstNo: string | null;
  email: string | null;
  phone: string | null;
  addressLine1: string | null;
  city: string | null;
  state: string | null;
  postcode: string | null;
  country: string | null;
  msic?: string | null;
  activity?: string | null;
};

export type ArMappedLine = {
  description: string;
  quantity: string;
  unitPrice: string;
  lineNet: string;
  taxAmount: string;
  taxRate: string;
  classificationCode: string | null;
};

export type ArMappedDocument = {
  sourceType: ArMyInvoisSource;
  codeNumber: string;
  issueDate: string;
  issueTime: string;
  currency: string;
  exchangeRate: string;
  subtotal: string;
  taxTotal: string;
  total: string;
  supplier: ArParty;
  buyer: ArParty;
  lines: ArMappedLine[];
  originalInvoiceNumber?: string | null;
  originalInvoiceUuid?: string | null;
};

function value(text: string) {
  return [{ _: text }];
}

function money(amount: string, currency: string) {
  if (!/^\d+(\.\d{1,4})?$/.test(amount)) {
    throw new Error(`MyInvois amount is not an exact decimal: ${amount}`);
  }
  return [{ _: amount, currencyID: currency }];
}

function requireText(label: string, input: string | null | undefined): string {
  if (!input || input.trim() === "") throw new Error(`${label} is required for MyInvois`);
  return input.trim();
}

export function validateArMyInvoisDocument(document: ArMappedDocument): void {
  requireText("Document number", document.codeNumber);
  requireText("Supplier TIN", document.supplier.tin);
  requireText("Supplier registration number", document.supplier.registrationNo);
  requireText("Supplier MSIC", document.supplier.msic);
  requireText("Supplier phone", document.supplier.phone);
  requireText("Buyer TIN", document.buyer.tin);
  requireText("Buyer registration number", document.buyer.registrationNo);
  requireText("Buyer phone", document.buyer.phone);
  if (document.lines.length === 0) throw new Error("MyInvois document requires at least one line");
  for (const line of document.lines) {
    requireText("Line classification", line.classificationCode);
  }
  if (document.sourceType !== "sales_invoice") {
    requireText("Original invoice number", document.originalInvoiceNumber);
    requireText("Original invoice UUID", document.originalInvoiceUuid);
  }
  money(document.subtotal, document.currency);
  money(document.taxTotal, document.currency);
  money(document.total, document.currency);
}

function party(partyInput: ArParty, includeSupplierFields: boolean) {
  const identifications = [
    { ID: [{ _: requireText("TIN", partyInput.tin), schemeID: "TIN" }] },
    {
      ID: [
        {
          _: requireText("Registration number", partyInput.registrationNo),
          schemeID: partyInput.registrationScheme,
        },
      ],
    },
    { ID: [{ _: partyInput.sstNo?.trim() || "NA", schemeID: "SST" }] },
  ];
  if (includeSupplierFields) {
    identifications.push({ ID: [{ _: "NA", schemeID: "TTX" }] });
  }
  return [
    {
      Party: [
        {
          ...(includeSupplierFields
            ? {
                IndustryClassificationCode: [
                  {
                    _: requireText("MSIC", partyInput.msic),
                    name: requireText("Business activity", partyInput.activity),
                  },
                ],
              }
            : {}),
          PartyIdentification: identifications,
          PostalAddress: [
            {
              CityName: value(requireText("City", partyInput.city)),
              PostalZone: value(partyInput.postcode ?? "NA"),
              CountrySubentityCode: value(partyInput.state ?? "17"),
              AddressLine: [{ Line: value(requireText("Address", partyInput.addressLine1)) }],
              Country: [
                {
                  IdentificationCode: [
                    {
                      _: partyInput.country ?? "MYS",
                      listID: "ISO3166-1",
                      listAgencyID: "6",
                    },
                  ],
                },
              ],
            },
          ],
          PartyLegalEntity: [{ RegistrationName: value(partyInput.name) }],
          Contact: [
            {
              Telephone: value(requireText("Phone", partyInput.phone)),
              ...(partyInput.email ? { ElectronicMail: value(partyInput.email) } : {}),
            },
          ],
        },
      ],
    },
  ];
}

export function mapArDocumentToMyInvois(document: ArMappedDocument) {
  validateArMyInvoisDocument(document);
  const currency = document.currency;
  const invoice: Record<string, unknown> = {
    ID: value(document.codeNumber),
    IssueDate: value(document.issueDate),
    IssueTime: value(document.issueTime),
    InvoiceTypeCode: [{ _: MYINVOIS_TYPE_CODES[document.sourceType], listVersionID: "1.1" }],
    DocumentCurrencyCode: value(currency),
    TaxCurrencyCode: value("MYR"),
    AccountingSupplierParty: party(document.supplier, true),
    AccountingCustomerParty: party(document.buyer, false),
    TaxTotal: [
      {
        TaxAmount: money(document.taxTotal, currency),
        TaxSubtotal: [
          {
            TaxableAmount: money(document.subtotal, currency),
            TaxAmount: money(document.taxTotal, currency),
            TaxCategory: [
              {
                ID: value(document.taxTotal === "0" || document.taxTotal === "0.0000" ? "06" : "02"),
                TaxScheme: [{ ID: [{ _: "OTH", schemeID: "UN/ECE 5153", schemeAgencyID: "6" }] }],
              },
            ],
          },
        ],
      },
    ],
    LegalMonetaryTotal: [
      {
        LineExtensionAmount: money(document.subtotal, currency),
        TaxExclusiveAmount: money(document.subtotal, currency),
        TaxInclusiveAmount: money(document.total, currency),
        PayableAmount: money(document.total, currency),
      },
    ],
    InvoiceLine: document.lines.map((line, index) => ({
      ID: value(String(index + 1)),
      InvoicedQuantity: [{ _: line.quantity, unitCode: "C62" }],
      LineExtensionAmount: money(line.lineNet, currency),
      TaxTotal: [
        {
          TaxAmount: money(line.taxAmount, currency),
          TaxSubtotal: [
            {
              TaxableAmount: money(line.lineNet, currency),
              TaxAmount: money(line.taxAmount, currency),
              Percent: value(line.taxRate),
              TaxCategory: [
                {
                  ID: value(line.taxAmount === "0" || line.taxAmount === "0.0000" ? "06" : "02"),
                  TaxScheme: [{ ID: [{ _: "OTH", schemeID: "UN/ECE 5153", schemeAgencyID: "6" }] }],
                },
              ],
            },
          ],
        },
      ],
      Item: [
        {
          CommodityClassification: [
            { ItemClassificationCode: [{ _: line.classificationCode, listID: "CLASS" }] },
          ],
          Description: value(line.description),
        },
      ],
      Price: [{ PriceAmount: money(line.unitPrice, currency) }],
      ItemPriceExtension: [{ Amount: money(line.lineNet, currency) }],
    })),
  };

  if (currency !== "MYR") {
    invoice.TaxExchangeRate = [
      {
        SourceCurrencyCode: value(currency),
        TargetCurrencyCode: value("MYR"),
        CalculationRate: value(document.exchangeRate),
      },
    ];
  }

  if (document.sourceType !== "sales_invoice") {
    invoice.BillingReference = [
      {
        InvoiceDocumentReference: [
          {
            ID: value(document.originalInvoiceNumber ?? ""),
            UUID: value(document.originalInvoiceUuid ?? ""),
          },
        ],
      },
    ];
  }

  return {
    _D: "urn:oasis:names:specification:ubl:schema:xsd:Invoice-2",
    _A: "urn:oasis:names:specification:ubl:schema:xsd:CommonAggregateComponents-2",
    _B: "urn:oasis:names:specification:ubl:schema:xsd:CommonBasicComponents-2",
    Invoice: [invoice],
  };
}

export function buildSubmissionEnvelope(codeNumber: string, document: unknown) {
  const canonical = JSON.stringify(document);
  return {
    documents: [
      {
        format: "JSON",
        document: Buffer.from(canonical, "utf8").toString("base64"),
        documentHash: createHash("sha256").update(canonical, "utf8").digest("hex"),
        codeNumber,
      },
    ],
    signatureRequired: true,
    liveSubmit: false,
  };
}
