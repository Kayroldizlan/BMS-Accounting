import { formatDocumentAmount, formatDocumentQuantity, presentText } from "@/lib/documents/format";

export type SalesDocumentParty = {
  name: string;
  lines: string[];
};

export type SalesDocumentLine = {
  id: string;
  description: string;
  quantity: string | number;
  unitPrice: string | number;
  taxAmount: string | number;
  lineTotal: string | number;
};

export function SalesDocument({
  documentTitle,
  documentNumber,
  status,
  unofficialDraft,
  company,
  customer,
  meta,
  currencyNotes,
  amountCurrency,
  lines,
  subtotal,
  taxTotal,
  total,
  terms,
}: {
  documentTitle: string;
  documentNumber: string | null;
  status: string;
  unofficialDraft: boolean;
  company: SalesDocumentParty;
  customer: SalesDocumentParty;
  meta: Array<{ label: string; value: string }>;
  currencyNotes: string[];
  amountCurrency: string | null;
  lines: SalesDocumentLine[];
  subtotal: string | number;
  taxTotal: string | number;
  total: string | number;
  terms?: string | null;
}) {
  const termsText = presentText(terms);

  return (
    <article className="sales-document mx-auto w-full max-w-[210mm] rounded-xl border bg-card p-5 text-card-foreground shadow-sm sm:p-8">
      {unofficialDraft ? (
        <p className="sales-document-draft mb-5 border border-foreground px-3 py-2 text-center text-sm font-semibold tracking-wide">
          DRAF — BUKAN DOKUMEN RASMI
        </p>
      ) : null}

      <header className="flex flex-col gap-6 border-b pb-5 sm:flex-row sm:justify-between">
        <div className="space-y-1">
          <p className="text-xs font-medium tracking-[0.16em] uppercase">Dokumen jualan</p>
          <h1 className="text-2xl font-semibold tracking-tight">{documentTitle}</h1>
          <p className="text-sm">Nombor: {documentNumber ?? "Belum ada nombor"}</p>
          <p className="text-sm">Status: {status}</p>
        </div>
        <div className="space-y-1 sm:text-right">
          <p className="text-lg font-semibold">{company.name}</p>
          {company.lines.map((line) => (
            <p key={line} className="text-sm">
              {line}
            </p>
          ))}
        </div>
      </header>

      <section className="mt-5 grid gap-5 sm:grid-cols-2">
        <div className="space-y-1">
          <p className="text-xs font-medium tracking-[0.14em] uppercase">Pelanggan</p>
          <p className="font-medium">{customer.name}</p>
          {customer.lines.map((line) => (
            <p key={line} className="text-sm">
              {line}
            </p>
          ))}
        </div>
        <dl className="grid gap-1 text-sm sm:justify-items-end">
          {meta.map((item) => (
            <div key={item.label} className="flex gap-3 sm:justify-end">
              <dt className="text-muted-foreground">{item.label}</dt>
              <dd className="font-medium">{item.value}</dd>
            </div>
          ))}
          {currencyNotes.map((note) => (
            <p key={note} className="text-muted-foreground sm:text-right">
              {note}
            </p>
          ))}
        </dl>
      </section>

      <div className="mt-6 overflow-x-auto">
        <table className="sales-document-table w-full border-collapse text-sm">
          <thead>
            <tr>
              <th className="border-b py-2 text-left font-medium">Keterangan</th>
              <th className="border-b py-2 text-right font-medium whitespace-nowrap">Kuantiti</th>
              <th className="border-b py-2 text-right font-medium whitespace-nowrap">Harga</th>
              <th className="border-b py-2 text-right font-medium whitespace-nowrap">Cukai</th>
              <th className="border-b py-2 text-right font-medium whitespace-nowrap">Jumlah</th>
            </tr>
          </thead>
          <tbody>
            {lines.map((line) => (
              <tr key={line.id}>
                <td className="border-b py-2 pr-3 align-top">{line.description}</td>
                <td className="border-b py-2 text-right align-top whitespace-nowrap">{formatDocumentQuantity(line.quantity)}</td>
                <td className="border-b py-2 text-right align-top whitespace-nowrap">{formatDocumentAmount(line.unitPrice, amountCurrency)}</td>
                <td className="border-b py-2 text-right align-top whitespace-nowrap">{formatDocumentAmount(line.taxAmount, amountCurrency)}</td>
                <td className="border-b py-2 text-right align-top whitespace-nowrap">{formatDocumentAmount(line.lineTotal, amountCurrency)}</td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>

      <dl className="mt-5 ml-auto grid w-full max-w-xs gap-1 text-sm">
        <div className="flex justify-between gap-4">
          <dt>Subjumlah</dt>
          <dd>{formatDocumentAmount(subtotal, amountCurrency)}</dd>
        </div>
        <div className="flex justify-between gap-4">
          <dt>Cukai</dt>
          <dd>{formatDocumentAmount(taxTotal, amountCurrency)}</dd>
        </div>
        <div className="flex justify-between gap-4 border-t pt-2 text-base font-semibold">
          <dt>Jumlah</dt>
          <dd>{formatDocumentAmount(total, amountCurrency)}</dd>
        </div>
      </dl>

      {termsText ? (
        <section className="mt-6 border-t pt-4 text-sm">
          <p className="font-medium">Terma</p>
          <p className="mt-1 whitespace-pre-wrap">{termsText}</p>
        </section>
      ) : null}
    </article>
  );
}

export function partyLines(values: Array<string | null | undefined>): string[] {
  return values.map((value) => presentText(value)).filter((value): value is string => Boolean(value));
}

export function customerPartyLines(customer: {
  customer_code?: string | null;
  registration_no?: string | null;
  tin?: string | null;
  sst_registration_no?: string | null;
  email?: string | null;
  phone?: string | null;
}, address: string | null): string[] {
  return partyLines([
    customer.customer_code ? `Kod ${customer.customer_code}` : null,
    address,
    customer.registration_no ? `No. pendaftaran ${customer.registration_no}` : null,
    customer.tin ? `TIN ${customer.tin}` : null,
    customer.sst_registration_no ? `SST ${customer.sst_registration_no}` : null,
    customer.email,
    customer.phone,
  ]);
}

export function companyPartyLines(company: {
  registration_no?: string | null;
  tin?: string | null;
}): string[] {
  return partyLines([
    company.registration_no ? `No. pendaftaran ${company.registration_no}` : null,
    company.tin ? `TIN ${company.tin}` : null,
  ]);
}

export { formatAddress } from "@/lib/documents/format";
