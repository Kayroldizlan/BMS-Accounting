import { parseMoney } from "@/lib/accounting/money";

const UNPOSTED_INVOICE = new Set(["draft", "approved"]);
const CREDITABLE_INVOICE = new Set(["posted", "partially_paid", "paid", "overdue"]);
const REVERSIBLE_JOURNAL_SOURCES = new Set(["manual", "opening_balance"]);

export const CREDITABLE_INVOICE_STATUSES = [...CREDITABLE_INVOICE];

export function canCreditInvoice(status: string, outstanding: string | number | null | undefined): boolean {
  if (!CREDITABLE_INVOICE.has(status)) return false;
  try {
    return parseMoney(String(outstanding ?? "0")) > 0n;
  } catch {
    return false;
  }
}

export function invoiceActions(
  invoice: { status: string; outstanding?: string | number | null },
  can: (permission: string) => boolean,
) {
  const unposted = UNPOSTED_INVOICE.has(invoice.status);
  return {
    post: unposted && can("ar.invoice.post"),
    cancel: unposted && can("ar.invoice.cancel"),
    credit: canCreditInvoice(invoice.status, invoice.outstanding) && can("ar.credit_note.create"),
  };
}

export function canReverseJournalSource(sourceType: string | null | undefined): boolean {
  return Boolean(sourceType && REVERSIBLE_JOURNAL_SOURCES.has(sourceType));
}

export function creditNoteHref(invoiceId: string): string {
  return `/app/sales/credit-notes?invoice=${encodeURIComponent(invoiceId)}`;
}

export type CorrectionAction = "cancel" | "reverse";

type CorrectionRule = {
  label: string;
  path: string;
  cancel: string | null;
  reverse: string;
  effect: string;
};

export const CORRECTION_RULES = {
  sales_credit_note: {
    label: "Nota kredit",
    path: "/app/sales/credit-notes",
    cancel: "ar.credit_note.create",
    reverse: "ar.credit_note.reverse",
    effect: "Songsangan memulihkan baki invois dan menterbalikkan jurnal nota kredit.",
  },
  stock_movement: {
    label: "Pergerakan stok",
    path: "/app/inventory/stock",
    cancel: null,
    reverse: "ops.reverse",
    effect: "Songsangan memulihkan kuantiti stok dan menterbalikkan jurnal pergerakan. Pergerakan daripada jualan tunai disongsangkan melalui jualan tunai itu.",
  },
  fixed_asset: {
    label: "Aset tetap",
    path: "/app/assets",
    cancel: "ops.asset.manage",
    reverse: "ops.reverse",
    effect: "Songsangkan semua susut nilai aset terlebih dahulu sebelum menyongsangkan aset.",
  },
  asset_depreciation: {
    label: "Susut nilai",
    path: "/app/assets",
    cancel: null,
    reverse: "ops.reverse",
    effect: "Songsangan mengurangkan susut nilai terkumpul dan menterbalikkan jurnalnya.",
  },
  equity_event: {
    label: "Modal",
    path: "/app/equity",
    cancel: "ops.equity.post",
    reverse: "ops.reverse",
    effect: "Songsangan menterbalikkan jurnal modal, ambilan, pinjaman atau pendapatan lain.",
  },
  cash_sale: {
    label: "Jualan tunai",
    path: "/app/sales/cash",
    cancel: "ops.cash_sale.post",
    reverse: "ops.reverse",
    effect: "Songsangan menterbalikkan jurnal jualan dan memulihkan stok yang dikeluarkan oleh jualan itu.",
  },
  cash_transfer: {
    label: "Pindahan",
    path: "/app/transfers",
    cancel: "ops.transfer.post",
    reverse: "ops.reverse",
    effect: "Songsangan mengembalikan amaun pindahan ke akaun sumber.",
  },
  expense: {
    label: "Perbelanjaan",
    path: "/app/expenses",
    cancel: "ops.expense.create",
    reverse: "ops.reverse",
    effect: "Songsangan menterbalikkan jurnal belanja dan mengembalikan tunai atau bank.",
  },
  daily_closing: {
    label: "Tutup harian",
    path: "/app/daily-close",
    cancel: null,
    reverse: "ops.reverse",
    effect: "Songsangan menterbalikkan jurnal selisih dan membenarkan tutup harian baharu pada tarikh yang sama.",
  },
} as const satisfies Record<string, CorrectionRule>;

export type CorrectableDocument = keyof typeof CORRECTION_RULES;

export function isCorrectableDocument(value: string): value is CorrectableDocument {
  return Object.hasOwn(CORRECTION_RULES, value);
}

export function correctionPermission(type: CorrectableDocument, action: CorrectionAction): string | null {
  const rule: CorrectionRule = CORRECTION_RULES[type];
  return action === "cancel" ? rule.cancel : rule.reverse;
}

export function correctionActionFor(
  type: CorrectableDocument,
  status: string,
  can: (permission: string) => boolean,
): CorrectionAction | null {
  const action: CorrectionAction | null = status === "draft" ? "cancel" : status === "posted" ? "reverse" : null;
  if (!action) return null;
  const permission = correctionPermission(type, action);
  return permission && can(permission) ? action : null;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function correctionTarget(type: CorrectableDocument, id: string, action: CorrectionAction): string {
  return `${type}:${id}:${action}`;
}

export function parseCorrectionInput(input: { target: string; date: string; reason: string }) {
  const [type = "", id = "", action = ""] = input.target.split(":");
  if (!isCorrectableDocument(type) || !UUID.test(id) || (action !== "cancel" && action !== "reverse")) {
    throw new Error("Pilih rekod yang hendak dibetulkan.");
  }
  const permission = correctionPermission(type, action);
  if (!permission) throw new Error("Jenis rekod ini tidak boleh dibatalkan.");
  const reason = input.reason.trim();
  if (!reason) throw new Error("Sebab pembetulan diperlukan.");
  if (reason.length > 500) throw new Error("Sebab pembetulan tidak boleh melebihi 500 aksara.");
  const date = input.date.trim();
  const parsed = new Date(`${date}T00:00:00Z`);
  if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || Number.isNaN(parsed.getTime()) || parsed.toISOString().slice(0, 10) !== date) {
    throw new Error("Tarikh pembetulan tidak sah.");
  }
  return { type, id, action: action as CorrectionAction, permission, date, reason };
}

const JOURNAL_SOURCE_PATHS: Record<string, string> = {
  sales_invoice: "/app/sales/invoices",
  sales_credit_note: "/app/sales/credit-notes",
  sales_debit_note: "/app/sales/debit-notes",
  customer_receipt: "/app/receipts",
  customer_refund: "/app/receipts",
  supplier_bill: "/app/purchases/bills",
  supplier_credit_note: "/app/purchases/adjustments",
  supplier_debit_note: "/app/purchases/adjustments",
  supplier_payment: "/app/purchases/payments",
  supplier_payment_allocation: "/app/purchases/payments",
  cash_sale: "/app/sales/cash",
  expense: "/app/expenses",
  payment_voucher: "/app/vouchers",
  cash_transfer: "/app/transfers",
  stock_receipt: "/app/inventory/stock",
  stock_adjustment: "/app/inventory/stock",
  fixed_asset: "/app/assets",
  equity_event: "/app/equity",
  loan_event: "/app/equity",
  other_income: "/app/equity",
  daily_close: "/app/daily-close",
};

export function journalSourcePath(sourceType: string | null | undefined): string | null {
  return sourceType && Object.hasOwn(JOURNAL_SOURCE_PATHS, sourceType) ? JOURNAL_SOURCE_PATHS[sourceType]! : null;
}

const ERROR_MESSAGES: Array<[string, string]> = [
  ["permission denied", "Anda tidak mempunyai kebenaran untuk tindakan ini."],
  ["already corrected", "Rekod ini sudah dibatalkan atau disongsangkan."],
  ["document not found", "Rekod tidak ditemui."],
  ["correction reason is required", "Sebab pembetulan diperlukan."],
  ["correction reason is too long", "Sebab pembetulan tidak boleh melebihi 500 aksara."],
  ["only a draft document can be cancelled", "Hanya rekod draf boleh dibatalkan."],
  ["only a posted document can be reversed", "Hanya rekod yang telah dipos boleh disongsangkan."],
  ["cannot be before the original", "Tarikh songsangan tidak boleh lebih awal daripada tarikh rekod asal."],
  ["locked or closed period", "Tempoh perakaunan untuk tarikh ini telah dikunci atau ditutup."],
  ["does not belong to a fiscal period", "Tarikh ini tiada dalam mana-mana tempoh perakaunan."],
  ["bank-reconciled", "Rekod ini telah dipadankan dengan penyata bank. Nyahpadan dahulu di halaman penyesuaian bank."],
  ["reverse the cash sale", "Songsangkan jualan tunai yang mencipta pergerakan stok ini."],
  ["MyInvois cannot be reversed", "Nota kredit yang berada dalam giliran atau telah dihantar ke MyInvois tidak boleh disongsangkan."],
  ["reverse the asset depreciation first", "Songsangkan susut nilai aset ini terlebih dahulu."],
  ["depreciation exceeds the depreciable amount", "Susut nilai melebihi baki boleh susut nilai aset."],
  ["depreciation date cannot be before", "Tarikh susut nilai tidak boleh lebih awal daripada tarikh perolehan aset."],
  ["depreciation amount must be positive", "Amaun susut nilai mesti lebih daripada sifar."],
  ["stock cannot go negative", "Kuantiti stok tidak mencukupi untuk tindakan ini."],
  ["stock quantity is required", "Masukkan kuantiti stok bagi produk yang dipilih."],
  ["product does not track stock", "Produk ini tidak menjejak stok."],
  ["credit note date cannot be before", "Tarikh nota kredit tidak boleh lebih awal daripada tarikh invois."],
  ["credit note tax exceeds", "Cukai nota kredit melebihi cukai invois."],
  ["credit exceeds the invoice outstanding balance", "Amaun nota kredit melebihi baki invois."],
  ["credit note amounts are invalid", "Amaun nota kredit tidak sah. Cukai tidak boleh melebihi amaun."],
  ["credit note is already posted", "Nota kredit ini bukan lagi draf."],
  ["only a draft", "Hanya rekod draf boleh dipos."],
  ["operations account mapping is missing", "Pemetaan akaun operasi belum ditetapkan."],
  ["system journals must be reversed", "Jurnal sistem mesti disongsangkan melalui dokumen sumbernya."],
  ["daily_closings_active_date_uidx", "Tutup harian untuk tarikh ini sudah wujud."],
  ["fixed_assets_company_id_asset_code_key", "Kod aset ini sudah digunakan."],
  ["cannot be restored", "Baki berkaitan tidak dapat dipulihkan."],
  ["does not match the source record", "Jurnal rekod ini tidak sepadan dengan dokumen sumber."],
  ["document journal is not posted", "Jurnal rekod ini tidak lagi berstatus dipos."],
  ["stock movement is missing or inconsistent", "Pergerakan stok jualan tunai ini tidak lengkap."],
  ["journal line does not match this bank account", "Baris jurnal ini bukan daripada akaun bank yang sama."],
  ["only a posted journal line can be matched", "Hanya baris jurnal yang telah dipos boleh dipadankan."],
  ["journal line is already matched", "Baris jurnal ini sudah dipadankan dengan penyata lain."],
  ["statement line is not matched", "Baris penyata ini belum dipadankan."],
  ["unavailable or incompatible account", "Jurnal mengandungi akaun yang tidak aktif atau tidak sah."],
];

export function friendlyAccountingError(message: string): string {
  for (const [fragment, translated] of ERROR_MESSAGES) {
    if (message.includes(fragment)) return translated;
  }
  return message;
}
