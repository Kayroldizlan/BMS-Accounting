import { formatMoney, parseMoney } from "@/lib/accounting/money";
import { MYINVOIS_TYPE_CODES, type ArMyInvoisSource } from "@/lib/myinvois/ar-mapping";

/**
 * Builds minified UBL 2.1 XML for MyInvois document version 1.1.
 * Output is already in Canonical XML 1.1 form, so the document digest is the
 * SHA-256 of the unsigned XML itself.
 */

export type XmlNode = {
  name: string;
  attrs?: Record<string, string>;
  namespaces?: Array<[string, string]>;
  children?: XmlNode[];
  text?: string;
  raw?: string;
};

export const UBL_NS = {
  invoice: "urn:oasis:names:specification:ubl:schema:xsd:Invoice-2",
  cac: "urn:oasis:names:specification:ubl:schema:xsd:CommonAggregateComponents-2",
  cbc: "urn:oasis:names:specification:ubl:schema:xsd:CommonBasicComponents-2",
};

export function escapeXmlText(value: string): string {
  return value.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/\r/g, "&#xD;");
}

function escapeXmlAttr(value: string): string {
  return value
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/"/g, "&quot;")
    .replace(/\t/g, "&#x9;")
    .replace(/\n/g, "&#xA;")
    .replace(/\r/g, "&#xD;");
}

export function serializeXml(node: XmlNode): string {
  if (node.raw !== undefined) return node.raw;
  const namespaces = (node.namespaces ?? [])
    .map(([prefix, uri]) => ` ${prefix ? `xmlns:${prefix}` : "xmlns"}="${escapeXmlAttr(uri)}"`)
    .join("");
  const attrs = Object.entries(node.attrs ?? {})
    .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0))
    .map(([key, value]) => ` ${key}="${escapeXmlAttr(value)}"`)
    .join("");
  const body = node.children ? node.children.map(serializeXml).join("") : escapeXmlText(node.text ?? "");
  return `<${node.name}${namespaces}${attrs}>${body}</${node.name}>`;
}

const agg = (name: string, ...children: Array<XmlNode | null | false>): XmlNode => ({
  name: `cac:${name}`,
  children: children.filter((child): child is XmlNode => Boolean(child)),
});
const basic = (name: string, text: string, attrs?: Record<string, string>): XmlNode => ({ name: `cbc:${name}`, text, attrs });

export type SourceParty = {
  name: string | null;
  tin: string | null;
  registration_no: string | null;
  scheme: "BRN" | "NRIC" | "PASSPORT" | "ARMY";
  sst_no?: string | null;
  email?: string | null;
  phone: string | null;
  address: string | null;
  address2?: string | null;
  city: string | null;
  state: string | null;
  postcode?: string | null;
  country: string | null;
  msic?: string | null;
  activity?: string | null;
};

export type SourceLine = {
  description: string;
  quantity: string;
  unit_price: string;
  net: string;
  tax: string;
  tax_rate?: string | null;
  tax_type?: string | null;
  classification: string | null;
};

export type MyInvoisSourceDocument = {
  source_type: ArMyInvoisSource;
  number: string | null;
  currency: string;
  exchange_rate: string;
  price_mode?: string;
  subtotal: string;
  tax_total: string;
  total: string;
  original_number?: string | null;
  original_uuid?: string | null;
  supplier: SourceParty;
  buyer: SourceParty;
  lines: SourceLine[];
};

export class MyInvoisDocumentError extends Error {
  constructor(public readonly problems: string[]) {
    super(`MyInvois document is incomplete: ${problems.join("; ")}`);
    this.name = "MyInvoisDocumentError";
  }
}

function clean(value: string | null | undefined): string {
  // Control characters are invalid in XML 1.0.
  return (value ?? "").replace(/[\u0000-\u001f\u007f]+/g, " ").replace(/\s+/g, " ").trim();
}

function decimal(value: bigint): string {
  const text = formatMoney(value);
  const [whole, fraction = ""] = text.split(".");
  const trimmed = fraction.replace(/0+$/, "");
  return `${whole}.${trimmed.padEnd(2, "0")}`;
}

function rateMillionths(rate: string | null | undefined): bigint {
  if (!rate || !/^\d+(\.\d+)?$/.test(rate)) return 0n;
  const [whole = "0", fraction = ""] = rate.split(".");
  return BigInt(whole) * 1_000_000n + BigInt((fraction + "000000").slice(0, 6));
}

function percentText(line: SourceLine, net: bigint, tax: bigint): string {
  // A rate with six decimals equals a percentage with four decimals.
  let basis = rateMillionths(line.tax_rate);
  if (basis > 0n) return decimal(basis);
  if (net > 0n && tax > 0n) {
    basis = (tax * 1_000_000n + net / 2n) / net;
  } else {
    basis = 0n;
  }
  return decimal(basis);
}


const REGISTRATION_LIMIT = { BRN: 20, NRIC: 12, PASSPORT: 12, ARMY: 12 } as const;

export function buildMyInvoisXml(source: MyInvoisSourceDocument, issuedAt: Date): XmlNode {
  const problems: string[] = [];
  const need = (label: string, value: string | null | undefined, max: number, pattern?: RegExp): string => {
    const text = clean(value);
    if (!text) problems.push(`${label} is required`);
    else if (text.length > max) problems.push(`${label} exceeds ${max} characters`);
    else if (pattern && !pattern.test(text)) problems.push(`${label} has an invalid format`);
    return text;
  };
  const optional = (label: string, value: string | null | undefined, max: number, pattern?: RegExp): string =>
    clean(value) ? need(label, value, max, pattern) : "";
  const amount = (label: string, value: string): bigint => {
    try {
      const parsed = parseMoney(value);
      if (parsed < 0n) problems.push(`${label} cannot be negative`);
      return parsed;
    } catch {
      problems.push(`${label} is not a valid amount`);
      return 0n;
    }
  };

  const currency = need("Currency", source.currency, 3, /^[A-Z]{3}$/);
  const money = (name: string, value: bigint) => basic(name, decimal(value), { currencyID: currency });

  const party = (role: "Supplier" | "Buyer", input: SourceParty): XmlNode => {
    const supplier = role === "Supplier";
    const scheme = input.scheme in REGISTRATION_LIMIT ? input.scheme : "BRN";
    const registration = clean(input.registration_no).replace(/-/g, "");
    const phone = clean(input.phone).replace(/[\s()-]/g, "");
    const country = need(`${role} country`, input.country, 3, /^[A-Z]{3}$/);
    const state =
      country === "MYS"
        ? need(`${role} state`, input.state, 2, /^(0[1-9]|1[0-6])$/)
        : optional(`${role} state`, input.state, 50) || "17";
    const postcode = optional(`${role} postcode`, input.postcode, country === "MYS" ? 5 : 50, country === "MYS" ? /^\d{5}$/ : undefined);
    const email = optional(`${role} email`, input.email, 320, /^[^\s@]+@[^\s@]+\.[^\s@]+$/);
    const sst = optional(`${role} SST number`, input.sst_no, 35, /^[A-Za-z0-9-]+(;[A-Za-z0-9-]+)?$/) || "NA";
    const address2 = optional(`${role} address line 2`, input.address2, 150);
    const id = (schemeID: string, value: string) => agg("PartyIdentification", basic("ID", value, { schemeID }));
    return agg(
      supplier ? "AccountingSupplierParty" : "AccountingCustomerParty",
      agg(
        "Party",
        supplier &&
          basic("IndustryClassificationCode", need("Supplier MSIC", input.msic, 5, /^\d{5}$/), {
            name: need("Supplier business activity", input.activity, 300),
          }),
        id("TIN", need(`${role} TIN`, input.tin, 14, /^[A-Za-z0-9]+$/)),
        id(scheme, need(`${role} registration number`, registration, REGISTRATION_LIMIT[scheme], /^[A-Za-z0-9]+$/)),
        id("SST", sst),
        supplier && id("TTX", "NA"),
        agg(
          "PostalAddress",
          basic("CityName", need(`${role} city`, input.city, 50)),
          postcode ? basic("PostalZone", postcode) : null,
          basic("CountrySubentityCode", state),
          agg("AddressLine", basic("Line", need(`${role} address`, input.address, 150))),
          address2 ? agg("AddressLine", basic("Line", address2)) : null,
          agg("Country", basic("IdentificationCode", country, { listID: "ISO3166-1", listAgencyID: "6" })),
        ),
        agg("PartyLegalEntity", basic("RegistrationName", need(`${role} name`, input.name, 300))),
        agg(
          "Contact",
          basic("Telephone", need(`${role} phone`, phone, 20, /^\+?\d{8,20}$/)),
          email ? basic("ElectronicMail", email) : null,
        ),
      ),
    );
  };

  const category = (type: string) =>
    agg("TaxCategory", basic("ID", type), agg("TaxScheme", basic("ID", "OTH", { schemeID: "UN/ECE 5153", schemeAgencyID: "6" })));

  const totals = new Map<string, { net: bigint; tax: bigint }>();
  let netSum = 0n;
  let taxSum = 0n;
  if (source.lines.length === 0) problems.push("At least one line is required");

  const lines = source.lines.map((line, index) => {
    const label = `Line ${index + 1}`;
    const quantity = amount(`${label} quantity`, line.quantity);
    const net = amount(`${label} net`, line.net);
    const tax = amount(`${label} tax`, line.tax);
    let unit = amount(`${label} unit price`, line.unit_price);
    if (quantity <= 0n) problems.push(`${label} quantity must be positive`);
    const rate = rateMillionths(line.tax_rate);
    if (source.price_mode === "inclusive" && rate > 0n) {
      const divisor = 1_000_000n + rate;
      unit = (unit * 1_000_000n + divisor / 2n) / divisor;
    }
    let subtotal = (quantity * unit + 5000n) / 10000n;
    if (subtotal < net && quantity > 0n) {
      unit = (net * 10000n + quantity - 1n) / quantity;
      subtotal = (quantity * unit + 5000n) / 10000n;
      while (subtotal < net) {
        unit += 1n;
        subtotal = (quantity * unit + 5000n) / 10000n;
      }
    }
    const discount = subtotal - net;
    const type = line.tax_type || (tax > 0n ? need(`${label} MyInvois tax type`, null, 2) : "06");
    if (type && !/^0[1-6]$/.test(type)) problems.push(`${label} MyInvois tax type is invalid`);
    if (type === "06" && tax > 0n) problems.push(`${label} has tax but tax type 06`);
    const bucket = totals.get(type) ?? { net: 0n, tax: 0n };
    totals.set(type, { net: bucket.net + net, tax: bucket.tax + tax });
    netSum += net;
    taxSum += tax;
    return agg(
      "InvoiceLine",
      basic("ID", String(index + 1)),
      basic("InvoicedQuantity", decimal(quantity), { unitCode: "C62" }),
      money("LineExtensionAmount", net),
      discount > 0n &&
        agg("AllowanceCharge", basic("ChargeIndicator", "false"), basic("AllowanceChargeReason", "Discount"), money("Amount", discount)),
      agg(
        "TaxTotal",
        money("TaxAmount", tax),
        agg(
          "TaxSubtotal",
          money("TaxableAmount", net),
          money("TaxAmount", tax),
          basic("Percent", percentText(line, net, tax)),
          category(type),
        ),
      ),
      agg(
        "Item",
        basic("Description", need(`${label} description`, line.description, 300)),
        agg(
          "CommodityClassification",
          basic("ItemClassificationCode", need(`${label} classification`, line.classification, 3, /^\d{3}$/), { listID: "CLASS" }),
        ),
      ),
      agg("Price", money("PriceAmount", unit)),
      agg("ItemPriceExtension", money("Amount", subtotal)),
    );
  });

  const subtotal = amount("Subtotal", source.subtotal);
  const taxTotal = amount("Tax total", source.tax_total);
  const total = amount("Total", source.total);
  if (netSum !== subtotal || taxSum !== taxTotal || subtotal + taxTotal !== total) {
    problems.push("Document totals do not match the lines");
  }

  const iso = issuedAt.toISOString();
  const isNote = source.source_type !== "sales_invoice";
  const root: XmlNode = {
    name: "Invoice",
    namespaces: [
      ["", UBL_NS.invoice],
      ["cac", UBL_NS.cac],
      ["cbc", UBL_NS.cbc],
    ],
    children: [
      basic("ID", need("Document number", source.number, 50)),
      basic("IssueDate", iso.slice(0, 10)),
      basic("IssueTime", `${iso.slice(11, 19)}Z`),
      basic("InvoiceTypeCode", MYINVOIS_TYPE_CODES[source.source_type], { listVersionID: "1.1" }),
      basic("DocumentCurrencyCode", currency),
      basic("TaxCurrencyCode", currency),
      isNote
        ? agg(
            "BillingReference",
            agg(
              "InvoiceDocumentReference",
              basic("ID", need("Original invoice number", source.original_number, 50)),
              basic("UUID", need("Original invoice UUID", source.original_uuid, 40)),
            ),
          )
        : null,
      party("Supplier", source.supplier),
      party("Buyer", source.buyer),
      currency !== "MYR"
        ? agg(
            "TaxExchangeRate",
            basic("SourceCurrencyCode", currency),
            basic("TargetCurrencyCode", "MYR"),
            basic("CalculationRate", need("Exchange rate", source.exchange_rate.replace(/(\.\d*?)0+$/, "$1").replace(/\.$/, ""), 15, /^\d+(\.\d+)?$/)),
          )
        : null,
      agg(
        "TaxTotal",
        money("TaxAmount", taxTotal),
        ...[...totals.entries()].map(([type, bucket]) =>
          agg("TaxSubtotal", money("TaxableAmount", bucket.net), money("TaxAmount", bucket.tax), category(type)),
        ),
      ),
      agg(
        "LegalMonetaryTotal",
        money("LineExtensionAmount", netSum),
        money("TaxExclusiveAmount", subtotal),
        money("TaxInclusiveAmount", total),
        money("PayableAmount", total),
      ),
      ...lines,
    ].filter((child): child is XmlNode => Boolean(child)),
  };
  if (problems.length > 0) throw new MyInvoisDocumentError(problems);
  return root;
}
