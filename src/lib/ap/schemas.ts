import { z } from "zod";

const money = z.string().regex(/^\d+(\.\d{1,4})?$/, "Amount must be a non-negative decimal with up to 4 places");
const quantity = z.string().regex(/^\d+(\.\d{1,4})?$/, "Quantity must be a positive decimal with up to 4 places");
const rate = z.string().regex(/^\d+(\.\d{1,8})?$/, "Exchange rate must be a positive decimal with up to 8 places");
const isoDate = z.string().regex(/^\d{4}-\d{2}-\d{2}$/);

export const supplierCreateSchema = z.object({
  companyId: z.string().uuid(),
  code: z.string().trim().min(1).max(40),
  registeredName: z.string().trim().min(1).max(200),
  tradingName: z.string().trim().max(200).nullable().optional(),
  registrationNo: z.string().trim().max(40).nullable().optional(),
  tin: z.string().trim().max(20).nullable().optional(),
  currency: z.string().length(3).default("MYR"),
  paymentTermDays: z.number().int().min(0).default(0),
  creditLimit: money.nullable().optional(),
  email: z.string().email().nullable().optional(),
  phone: z.string().trim().max(30).nullable().optional(),
});

export const supplierUpdateSchema = z.object({
  registeredName: z.string().trim().min(1).max(200),
  email: z.string().email().nullable().optional(),
  phone: z.string().trim().max(30).nullable().optional(),
  creditLimit: money.nullable().optional(),
  status: z.enum(["active", "inactive"]).optional(),
});

export const billCreateSchema = z.object({
  companyId: z.string().uuid(),
  supplierId: z.string().uuid(),
  supplierInvoiceNumber: z.string().trim().min(1).max(60),
  invoiceDate: isoDate,
  receivedDate: isoDate,
  dueDate: isoDate,
  currency: z.string().length(3).default("MYR"),
  exchangeRate: rate.default("1"),
  priceMode: z.enum(["exclusive", "inclusive"]).default("exclusive"),
  purchaseOrderId: z.string().uuid().nullable().optional(),
  lines: z.array(z.object({
    description: z.string().trim().min(1).max(300),
    quantity,
    unitPrice: money,
    discountAmount: money.default("0"),
    taxCodeId: z.string().uuid().nullable().optional(),
    expenseAccountId: z.string().uuid(),
    purchaseOrderLineId: z.string().uuid().nullable().optional(),
    costCentre: z.string().trim().max(40).nullable().optional(),
  })).min(1),
});

export const paymentCreateSchema = z.object({
  companyId: z.string().uuid(),
  supplierId: z.string().uuid(),
  paymentDate: isoDate,
  method: z.enum(["bank_transfer", "cheque", "cash", "online_transfer", "other"]),
  amount: money,
  currency: z.string().length(3).default("MYR"),
  exchangeRate: rate.default("1"),
  bankAccountId: z.string().uuid().nullable().optional(),
});

export const allocationSchema = z.object({
  billId: z.string().uuid(),
  amount: money,
  idempotencyKey: z.string().trim().min(1).max(80).optional(),
});

export const postSchema = z.object({
  idempotencyKey: z.string().trim().min(1).max(80).optional(),
});

export const statementSchema = z.object({
  companyId: z.string().uuid(),
  supplierId: z.string().uuid(),
  from: isoDate,
  to: isoDate,
});

export const agingSchema = z.object({
  companyId: z.string().uuid(),
  asOf: isoDate,
});
