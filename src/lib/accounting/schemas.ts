import { z } from "zod";

import { parseMoney } from "@/lib/accounting/money";

const money = z
  .string()
  .regex(/^\d+(\.\d{1,4})?$/, "Amount must be a non-negative MYR decimal with up to 4 places");

export const journalLineSchema = z
  .object({
    accountId: z.string().uuid(),
    description: z.string().max(200).optional(),
    debit: money,
    credit: money,
  })
  .refine((line) => !(parseMoney(line.debit) > 0n && parseMoney(line.credit) > 0n), {
    message: "A line cannot contain both a debit and a credit",
  });

export const draftJournalSchema = z.object({
  companyId: z.string().uuid(),
  branchId: z.string().uuid().nullable().optional(),
  journalDate: z.string().regex(/^\d{4}-\d{2}-\d{2}$/),
  description: z.string().max(300).default(""),
  lines: z.array(journalLineSchema).min(2),
});

export const reversalSchema = z.object({
  reversalDate: z.string().regex(/^\d{4}-\d{2}-\d{2}$/),
  reason: z.string().trim().min(1).max(300),
});

export const openingBalanceSchema = z.object({
  companyId: z.string().uuid(),
  fiscalYearId: z.string().uuid(),
  journalDate: z.string().regex(/^\d{4}-\d{2}-\d{2}$/),
  lines: z.array(journalLineSchema).min(2),
});

export const fiscalYearSchema = z.object({
  companyId: z.string().uuid(),
  startYear: z.number().int().min(2000).max(2100),
});

export const accountSchema = z.object({
  companyId: z.string().uuid(),
  code: z.string().trim().min(1).max(20),
  name: z.string().trim().min(1).max(120),
  accountTypeCode: z.string().min(1),
  parentId: z.string().uuid().nullable().optional(),
  isControl: z.boolean().default(false),
  isPostable: z.boolean().default(true),
});
