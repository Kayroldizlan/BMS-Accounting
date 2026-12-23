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
  creditOverride: z.boolean().optional(),
  overrideReason: z.string().trim().min(1).max(300).optional(),
});

export const reasonSchema = z.object({
  reason: z.string().trim().min(1).max(300),
  idempotencyKey: z.string().trim().min(1).max(80).optional(),
});

export const requisitionCreateSchema = z.object({
  companyId: z.string().uuid(),
  requestedDate: isoDate,
  department: z.string().trim().max(80).nullable().optional(),
  requiredDate: isoDate.nullable().optional(),
  description: z.string().trim().max(300).nullable().optional(),
  costCentre: z.string().trim().max(40).nullable().optional(),
  lines: z.array(z.object({
    description: z.string().trim().min(1).max(300),
    quantity,
    estimatedUnitPrice: money,
    unitOfMeasure: z.string().trim().max(20).optional(),
  })).min(1),
});

export const requisitionUpdateSchema = z.object({
  description: z.string().trim().max(300).nullable().optional(),
  lines: requisitionCreateSchema.shape.lines,
});

export const decisionSchema = z.object({
  reason: z.string().trim().max(300).nullable().optional(),
});

export const purchaseOrderCreateSchema = z.object({
  companyId: z.string().uuid(),
  supplierId: z.string().uuid(),
  orderDate: isoDate,
  currency: z.string().length(3).default("MYR"),
  exchangeRate: rate.default("1"),
  requisitionId: z.string().uuid().nullable().optional(),
  idempotencyKey: z.string().trim().min(1).max(80).optional(),
  lines: z.array(z.object({
    description: z.string().trim().min(1).max(300),
    quantity,
    unitPrice: money,
    discountAmount: money.default("0"),
    requisitionLineId: z.string().uuid().nullable().optional(),
  })).min(1),
});

export const purchaseOrderUpdateSchema = z.object({
  lines: purchaseOrderCreateSchema.shape.lines,
});

export const convertRequisitionSchema = purchaseOrderCreateSchema.omit({ companyId: true, requisitionId: true }).extend({
  idempotencyKey: z.string().trim().min(1).max(80),
});

export const goodsReceiptCreateSchema = z.object({
  purchaseOrderId: z.string().uuid(),
  receiptDate: isoDate,
  deliveryOrderReference: z.string().trim().max(80).nullable().optional(),
  lines: z.array(z.object({
    purchaseOrderLineId: z.string().uuid(),
    receivedQuantity: quantity,
    acceptedQuantity: quantity,
    rejectedQuantity: money.default("0"),
    rejectionReason: z.string().trim().max(300).nullable().optional(),
  })).min(1),
});

export const adjustmentCreateSchema = z.object({
  companyId: z.string().uuid(),
  supplierId: z.string().uuid(),
  adjustmentType: z.enum(["supplier_credit_note", "supplier_debit_note"]),
  adjustmentDate: isoDate,
  billId: z.string().uuid().nullable().optional(),
  currency: z.string().length(3).default("MYR"),
  exchangeRate: rate.default("1"),
  priceMode: z.enum(["exclusive", "inclusive"]).default("exclusive"),
  lines: z.array(z.object({
    description: z.string().trim().min(1).max(300),
    amount: money,
    taxAmount: money.optional(),
    taxCodeId: z.string().uuid().nullable().optional(),
    expenseAccountId: z.string().uuid(),
  })).min(1),
});

export const creditAllocationSchema = z.object({
  billId: z.string().uuid(),
  amount: money,
  idempotencyKey: z.string().trim().min(1).max(80).optional(),
});

export const openingImportSchema = z.object({
  companyId: z.string().uuid(),
  fiscalYearId: z.string().uuid(),
  openingDate: isoDate,
  sourceReference: z.string().trim().min(1).max(80),
  items: z.array(z.object({
    supplierId: z.string().uuid(),
    documentReference: z.string().trim().max(80).optional(),
    documentDate: isoDate.optional(),
    dueDate: isoDate.optional(),
    currency: z.string().length(3).default("MYR"),
    exchangeRate: rate.default("1"),
    amount: money,
  })).min(1),
});

export const statementSchema = z.object({
  companyId: z.string().uuid(),
  supplierId: z.string().uuid(),
  from: isoDate,
  to: isoDate,
  asOf: isoDate.optional(),
});

export const agingSchema = z.object({
  companyId: z.string().uuid(),
  asOf: isoDate,
});
