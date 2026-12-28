import { z } from "zod";

const money = z.string().regex(/^\d+(\.\d{1,4})?$/, "Amount must be a non-negative decimal with up to 4 places");
const quantity = z.string().regex(/^\d+(\.\d{1,4})?$/, "Quantity must be a positive decimal with up to 4 places");
const isoDate = z.string().regex(/^\d{4}-\d{2}-\d{2}$/);

export const customerCreateSchema = z.object({
  companyId: z.string().uuid(),
  code: z.string().trim().min(1).max(40),
  name: z.string().trim().min(1).max(200),
  customerType: z.enum(["individual", "business"]),
  residency: z.enum(["local", "foreign"]).default("local"),
  tin: z.string().trim().max(20).nullable().optional(),
  currency: z.string().length(3).default("MYR"),
  registrationNo: z.string().trim().max(40).nullable().optional(),
  sstRegistrationNo: z.string().trim().max(40).nullable().optional(),
  email: z.string().email().nullable().optional(),
  phone: z.string().trim().max(30).nullable().optional(),
  paymentTermId: z.string().uuid().nullable().optional(),
  taxCodeId: z.string().uuid().nullable().optional(),
  creditLimit: money.nullable().optional(),
});

export const customerUpdateSchema = z.object({
  name: z.string().trim().min(1).max(200),
  email: z.string().email().nullable().optional(),
  phone: z.string().trim().max(30).nullable().optional(),
  tin: z.string().trim().max(20).nullable().optional(),
  creditLimit: money.nullable().optional(),
  status: z.enum(["active", "suspended", "inactive"]).optional(),
});

export const fulfilmentSchema = z.object({
  fulfilmentDate: isoDate,
  idempotencyKey: z.string().trim().min(1).max(80).optional(),
  lines: z.array(z.object({ orderLineId: z.string().uuid(), quantity })).min(1),
});

export const fulfilmentReverseSchema = z.object({
  reason: z.string().trim().min(1).max(300),
});

export const invoicePostSchema = z.object({
  creditOverride: z.boolean().default(false),
  overrideReason: z.string().trim().min(1).max(300).optional(),
});

export const documentLineSchema = z.object({
  description: z.string().trim().min(1).max(300),
  quantity,
  unitPrice: money,
  discountAmount: money.default("0"),
  taxCodeId: z.string().uuid().nullable().optional(),
  classificationCode: z.string().trim().max(3).nullable().optional(),
});

export const quotationCreateSchema = z.object({
  companyId: z.string().uuid(),
  customerId: z.string().uuid(),
  quotationDate: isoDate,
  expiryDate: isoDate,
  priceMode: z.enum(["exclusive", "inclusive"]).default("exclusive"),
  documentDiscount: money.default("0"),
  terms: z.string().max(2000).default(""),
  internalNotes: z.string().max(2000).default(""),
  lines: z.array(documentLineSchema).min(1),
});

export const orderCreateSchema = z.object({
  companyId: z.string().uuid(),
  customerId: z.string().uuid(),
  orderDate: isoDate,
  lines: z.array(documentLineSchema).min(1),
});

export const invoiceCreateSchema = z.object({
  companyId: z.string().uuid(),
  customerId: z.string().uuid(),
  invoiceDate: isoDate,
  dueDate: isoDate,
  currency: z.string().length(3).default("MYR"),
  exchangeRate: z.string().regex(/^\d+(\.\d{1,8})?$/).default("1"),
  priceMode: z.enum(["exclusive", "inclusive"]).default("exclusive"),
  documentDiscount: money.default("0"),
  lines: z.array(documentLineSchema).min(1),
  salesOrderId: z.string().uuid().optional(),
  quantities: z
    .array(z.object({ orderLineId: z.string().uuid(), quantity }))
    .optional(),
});

export const noteCreateSchema = z.object({
  invoiceId: z.string().uuid().optional(),
  companyId: z.string().uuid().optional(),
  customerId: z.string().uuid().optional(),
  noteDate: isoDate,
  lines: z
    .array(
      z.object({
        description: z.string().trim().min(1).max(300),
        quantity: quantity.optional(),
        amount: money,
        taxAmount: money.default("0"),
        invoiceLineId: z.string().uuid().nullable().optional(),
      }),
    )
    .min(1),
});

export const receiptCreateSchema = z.object({
  companyId: z.string().uuid(),
  customerId: z.string().uuid(),
  receiptDate: isoDate,
  method: z.enum(["cash", "bank", "online", "cheque"]),
  amount: money,
  currency: z.string().length(3).default("MYR"),
  exchangeRate: z.string().regex(/^\d+(\.\d{1,8})?$/).default("1"),
});

export const allocationSchema = z.object({
  invoiceId: z.string().uuid(),
  amount: money,
});

export const statementQuerySchema = z.object({
  companyId: z.string().uuid(),
  customerId: z.string().uuid(),
  from: isoDate,
  to: isoDate,
});

export const agingQuerySchema = z.object({
  companyId: z.string().uuid(),
  asOf: isoDate,
});

export const myinvoisSubmitSchema = z.object({
  companyId: z.string().uuid(),
  sourceType: z.enum(["sales_invoice", "sales_credit_note", "sales_debit_note"]),
  sourceId: z.string().uuid(),
  environment: z.enum(["sandbox", "production"]).default("sandbox"),
});

export const myinvoisStatusQuerySchema = z.object({
  companyId: z.string().uuid(),
  sourceType: z.enum(["sales_invoice", "sales_credit_note", "sales_debit_note"]),
  sourceId: z.string().uuid(),
  environment: z.enum(["sandbox", "production"]).default("sandbox"),
});

export const myinvoisActionSchema = z.object({
  submissionId: z.string().uuid(),
  action: z.enum(["retry", "refresh", "cancel"]),
  reason: z.string().trim().min(1).max(300).optional(),
});

export const myinvoisRejectSchema = z.object({
  companyId: z.string().uuid(),
  environment: z.enum(["sandbox", "production"]).default("sandbox"),
  uuid: z.string().trim().regex(/^[A-Za-z0-9]{10,40}$/),
  reason: z.string().trim().min(1).max(300),
});
