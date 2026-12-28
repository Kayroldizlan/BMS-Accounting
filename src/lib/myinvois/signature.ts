import { createHash, createPrivateKey, createSign, createVerify, X509Certificate, type KeyObject } from "node:crypto";

import { escapeXmlText, serializeXml, type XmlNode } from "@/lib/myinvois/xml";

/**
 * XAdES signature for MyInvois XML documents.
 * https://sdk.myinvois.hasil.gov.my/signature-creation/
 * Digest inputs follow the official signed sample /files/one-doc-signed.xml.
 */

const DS = "http://www.w3.org/2000/09/xmldsig#";
const XADES = "http://uri.etsi.org/01903/v1.3.2#";
const SHA256 = "http://www.w3.org/2001/04/xmlenc#sha256";
const C14N = "http://www.w3.org/2001/10/xml-exc-c14n#";
const XPATH = "http://www.w3.org/TR/1999/REC-xpath-19991116";
const EXTENSION_URI = "urn:oasis:names:specification:ubl:dsig:enveloped:xades";
const SIGNATURE_ID = "urn:oasis:names:specification:ubl:signature:Invoice";
const DOCUMENT_SIGNING_EKU = "1.3.6.1.4.1.311.10.3.12";

export type SigningIdentity = {
  certificateDer: Buffer;
  issuerName: string;
  serialNumber: string;
  /** RSA PKCS#1 v1.5 signature over SHA-256 of the given content. */
  sign: (content: Buffer) => Buffer;
};

export type LoadedSigner = SigningIdentity & {
  subject: string;
  tin: string | null;
  registrationNo: string | null;
  expiresAt: Date;
};

const sha256 = (content: string | Buffer) => createHash("sha256").update(content).digest("base64");

function dnParts(dn: string): Array<[string, string]> {
  return dn
    .split("\n")
    .filter(Boolean)
    .map((part) => {
      const index = part.indexOf("=");
      return [part.slice(0, index), part.slice(index + 1)] as [string, string];
    });
}

const DN_NAMES: Record<string, string> = { emailAddress: "E", serialNumber: "SERIALNUMBER", organizationIdentifier: "OID.2.5.4.97" };

export function issuerNameOf(certificate: X509Certificate): string {
  return dnParts(certificate.issuer)
    .reverse()
    .map(([key, value]) => {
      const name = DN_NAMES[key] ?? key;
      const quoted = /[,+="<>;\n]/.test(value) ? `"${value.replace(/"/g, '""')}"` : value;
      return `${name}=${quoted}`;
    })
    .join(", ");
}

export function serialNumberOf(certificate: X509Certificate): string {
  return BigInt(`0x${certificate.serialNumber}`).toString(10);
}

export function rsaSigner(privateKey: KeyObject) {
  return (content: Buffer) => createSign("RSA-SHA256").update(content).sign(privateKey);
}

export function loadSigner(certificatePem: string, privateKeyPem: string, now = new Date()): LoadedSigner {
  let certificate: X509Certificate;
  let privateKey: KeyObject;
  try {
    certificate = new X509Certificate(certificatePem);
  } catch {
    throw new Error("MyInvois signing certificate is not a valid PEM certificate");
  }
  try {
    privateKey = createPrivateKey(privateKeyPem);
  } catch {
    throw new Error("MyInvois private key is not a valid unencrypted PEM key");
  }
  if (privateKey.asymmetricKeyType !== "rsa") throw new Error("MyInvois signing key must be RSA");
  if (!certificate.checkPrivateKey(privateKey)) throw new Error("MyInvois private key does not match the certificate");
  const expiresAt = new Date(certificate.validTo);
  if (new Date(certificate.validFrom) > now || expiresAt <= now) throw new Error("MyInvois signing certificate is not currently valid");
  if (!certificate.keyUsage?.includes(DOCUMENT_SIGNING_EKU)) {
    throw new Error("MyInvois signing certificate lacks the Document Signing key usage");
  }
  const subject = Object.fromEntries(dnParts(certificate.subject));
  return {
    certificateDer: certificate.raw,
    issuerName: issuerNameOf(certificate),
    serialNumber: serialNumberOf(certificate),
    sign: rsaSigner(privateKey),
    subject: subject.CN ?? subject.O ?? "",
    tin: subject.organizationIdentifier ?? null,
    registrationNo: subject.serialNumber ?? null,
    expiresAt,
  };
}

function signedProperties(input: { signingTime: string; certDigest: string; issuerName: string; serialNumber: string }, forDigest: boolean) {
  const xades = forDigest ? ` xmlns:xades="${XADES}"` : "";
  const ds = forDigest ? ` xmlns:ds="${DS}"` : "";
  const field = (name: string, value: string) => `<ds:${name}${ds}>${escapeXmlText(value)}</ds:${name}>`;
  return (
    `<xades:SignedProperties Id="id-xades-signed-props"${xades}><xades:SignedSignatureProperties>` +
    `<xades:SigningTime>${input.signingTime}</xades:SigningTime><xades:SigningCertificate><xades:Cert>` +
    `<xades:CertDigest><ds:DigestMethod Algorithm="${SHA256}"${ds} />${field("DigestValue", input.certDigest)}</xades:CertDigest>` +
    `<xades:IssuerSerial>${field("X509IssuerName", input.issuerName)}${field("X509SerialNumber", input.serialNumber)}</xades:IssuerSerial>` +
    `</xades:Cert></xades:SigningCertificate></xades:SignedSignatureProperties></xades:SignedProperties>`
  );
}

export function propertiesDigest(input: Parameters<typeof signedProperties>[0]): string {
  return sha256(signedProperties(input, true));
}

export function signMyInvoisXml(root: XmlNode, identity: SigningIdentity, signedAt: Date): string {
  const unsigned = Buffer.from(serializeXml(root), "utf8");
  const docDigest = sha256(unsigned);
  const signature = identity.sign(unsigned).toString("base64");
  const props = {
    signingTime: `${signedAt.toISOString().slice(0, 19)}Z`,
    certDigest: sha256(identity.certificateDer),
    issuerName: identity.issuerName,
    serialNumber: identity.serialNumber,
  };
  const digestMethod = `<ds:DigestMethod Algorithm="${SHA256}"/>`;
  const transform = (xpath: string) => `<ds:Transform Algorithm="${XPATH}"><ds:XPath>${xpath}</ds:XPath></ds:Transform>`;
  const extension =
    `<UBLExtensions xmlns="urn:oasis:names:specification:ubl:schema:xsd:CommonExtensionComponents-2"><UBLExtension>` +
    `<ExtensionURI>${EXTENSION_URI}</ExtensionURI><ExtensionContent>` +
    `<sig:UBLDocumentSignatures xmlns:sig="urn:oasis:names:specification:ubl:schema:xsd:CommonSignatureComponents-2" xmlns:sac="urn:oasis:names:specification:ubl:schema:xsd:SignatureAggregateComponents-2" xmlns:sbc="urn:oasis:names:specification:ubl:schema:xsd:SignatureBasicComponents-2">` +
    `<sac:SignatureInformation><cbc:ID>urn:oasis:names:specification:ubl:signature:1</cbc:ID>` +
    `<sbc:ReferencedSignatureID>${SIGNATURE_ID}</sbc:ReferencedSignatureID>` +
    `<ds:Signature xmlns:ds="${DS}" Id="signature"><ds:SignedInfo><ds:CanonicalizationMethod Algorithm="${C14N}"/>` +
    `<ds:SignatureMethod Algorithm="http://www.w3.org/2001/04/xmldsig-more#rsa-sha256"/>` +
    `<ds:Reference Id="id-doc-signed-data" URI=""><ds:Transforms>` +
    transform("not(//ancestor-or-self::ext:UBLExtensions)") +
    transform("not(//ancestor-or-self::cac:Signature)") +
    `<ds:Transform Algorithm="${C14N}"/></ds:Transforms>${digestMethod}<ds:DigestValue>${docDigest}</ds:DigestValue></ds:Reference>` +
    `<ds:Reference Type="http://www.w3.org/2000/09/xmldsig#SignatureProperties" URI="#id-xades-signed-props">` +
    `${digestMethod}<ds:DigestValue>${propertiesDigest(props)}</ds:DigestValue></ds:Reference></ds:SignedInfo>` +
    `<ds:SignatureValue>${signature}</ds:SignatureValue>` +
    `<ds:KeyInfo><ds:X509Data><ds:X509Certificate>${identity.certificateDer.toString("base64")}</ds:X509Certificate></ds:X509Data></ds:KeyInfo>` +
    `<ds:Object><xades:QualifyingProperties xmlns:xades="${XADES}" Target="signature">${signedProperties(props, false)}</xades:QualifyingProperties></ds:Object>` +
    `</ds:Signature></sac:SignatureInformation></sig:UBLDocumentSignatures></ExtensionContent></UBLExtension></UBLExtensions>`;

  const children = [...(root.children ?? [])];
  const supplierIndex = children.findIndex((child) => child.name === "cac:AccountingSupplierParty");
  if (supplierIndex < 0) throw new Error("MyInvois document has no supplier");
  children.splice(supplierIndex, 0, {
    name: "cac:Signature",
    children: [
      { name: "cbc:ID", text: SIGNATURE_ID },
      { name: "cbc:SignatureMethod", text: EXTENSION_URI },
    ],
  });
  return serializeXml({ ...root, children: [{ name: "UBLExtensions", raw: extension }, ...children] });
}

/** Recomputes the digests of a signed document produced by signMyInvoisXml. */
export function verifyMyInvoisXml(xml: string, publicKey?: KeyObject): boolean {
  const pick = (tag: string) => xml.match(new RegExp(`<${tag}>([^<]*)</${tag}>`))?.[1] ?? "";
  const digests = [...xml.matchAll(/<ds:DigestValue>([^<]*)<\/ds:DigestValue>/g)].map((match) => match[1]);
  const unsigned = xml
    .replace(/<UBLExtensions[\s\S]*?<\/UBLExtensions>/, "")
    .replace(/<cac:Signature>[\s\S]*?<\/cac:Signature>/, "");
  const certificateDer = Buffer.from(pick("ds:X509Certificate"), "base64");
  const unescape = (value: string) => value.replace(/&lt;/g, "<").replace(/&gt;/g, ">").replace(/&amp;/g, "&");
  const props = {
    signingTime: pick("xades:SigningTime"),
    certDigest: sha256(certificateDer),
    issuerName: unescape(pick("ds:X509IssuerName")),
    serialNumber: pick("ds:X509SerialNumber"),
  };
  if (digests[0] !== sha256(unsigned) || digests[1] !== propertiesDigest(props) || digests[2] !== props.certDigest) return false;
  const key = publicKey ?? new X509Certificate(certificateDer).publicKey;
  return createVerify("RSA-SHA256").update(unsigned, "utf8").verify(key, Buffer.from(pick("ds:SignatureValue"), "base64"));
}

export function submissionDocument(codeNumber: string, xml: string) {
  const bytes = Buffer.from(xml, "utf8");
  if (bytes.length > 300 * 1024) throw new Error("MyInvois document exceeds 300 KB");
  return {
    format: "XML",
    document: bytes.toString("base64"),
    documentHash: createHash("sha256").update(bytes).digest("hex"),
    codeNumber,
  };
}
