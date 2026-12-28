import "server-only";

import { canReverseJournalSource } from "@/lib/accounting/corrections";
import { assertBalancedJournal } from "@/lib/accounting/money";
import type { draftJournalSchema, openingBalanceSchema } from "@/lib/accounting/schemas";
import { createReadClient } from "@/lib/supabase/read";
import type { z } from "zod";

type DraftJournal = z.infer<typeof draftJournalSchema>;
type OpeningBalances = z.infer<typeof openingBalanceSchema>;

async function client() {
  return createReadClient();
}

export async function createDraftJournal(input: DraftJournal) {
  assertBalancedJournal(input.lines);
  const supabase = await client();
  const { data: journal, error } = await supabase
    .from("journal_entries")
    .insert({
      company_id: input.companyId,
      branch_id: input.branchId ?? null,
      journal_date: input.journalDate,
      description: input.description,
      status: "draft",
      source_type: "manual",
    })
    .select("id")
    .single();
  if (error || !journal) {
    throw new Error("Draft journal could not be created");
  }

  const { error: lineError } = await supabase.from("journal_lines").insert(
    input.lines.map((line, index) => ({
      company_id: input.companyId,
      journal_id: journal.id,
      line_number: index + 1,
      account_id: line.accountId,
      description: line.description ?? "",
      debit: line.debit,
      credit: line.credit,
    })),
  );
  if (lineError) {
    await supabase.from("journal_entries").delete().eq("id", journal.id).eq("status", "draft");
    throw new Error("Draft journal lines could not be saved");
  }
  return journal.id as string;
}

export async function replaceDraftJournal(journalId: string, input: DraftJournal) {
  assertBalancedJournal(input.lines);
  const supabase = await client();
  const { data: existing, error } = await supabase
    .from("journal_entries")
    .select("id, status, company_id")
    .eq("id", journalId)
    .maybeSingle();
  if (error || !existing || existing.status !== "draft" || existing.company_id !== input.companyId) {
    throw new Error("Only a draft journal in the same company can be edited");
  }

  const { error: headerError } = await supabase
    .from("journal_entries")
    .update({
      journal_date: input.journalDate,
      description: input.description,
      branch_id: input.branchId ?? null,
    })
    .eq("id", journalId)
    .eq("status", "draft");
  if (headerError) throw new Error("Draft journal could not be updated");

  const { error: deleteError } = await supabase.from("journal_lines").delete().eq("journal_id", journalId);
  if (deleteError) throw new Error("Draft journal lines could not be replaced");

  const { error: lineError } = await supabase.from("journal_lines").insert(
    input.lines.map((line, index) => ({
      company_id: input.companyId,
      journal_id: journalId,
      line_number: index + 1,
      account_id: line.accountId,
      description: line.description ?? "",
      debit: line.debit,
      credit: line.credit,
    })),
  );
  if (lineError) throw new Error("Draft journal lines could not be saved");
}

async function rpc(name: string, args: Record<string, unknown>) {
  const supabase = await client();
  const { data, error } = await supabase.rpc(name, args);
  if (error) {
    throw new Error(error.message);
  }
  return data;
}

export function postJournal(journalId: string) {
  return rpc("post_journal", { p_journal_id: journalId });
}

export async function reverseJournal(journalId: string, reversalDate: string, reason: string) {
  const supabase = await client();
  const { data: journal, error } = await supabase
    .from("journal_entries")
    .select("source_type")
    .eq("id", journalId)
    .maybeSingle();
  if (error || !journal) throw new Error("journal not found");
  if (!canReverseJournalSource(journal.source_type)) {
    throw new Error("Jurnal sistem hanya boleh dibetulkan melalui dokumen sumbernya");
  }
  return rpc("reverse_journal", {
    p_journal_id: journalId,
    p_reversal_date: reversalDate,
    p_reason: reason,
  });
}

export function cancelDraftJournal(journalId: string) {
  return rpc("cancel_draft_journal", { p_journal_id: journalId });
}

export function createFiscalYear(companyId: string, startYear: number) {
  return rpc("create_fiscal_year", { p_company_id: companyId, p_start_year: startYear });
}

export function lockFiscalPeriod(periodId: string) {
  return rpc("lock_fiscal_period", { p_period_id: periodId });
}

export function unlockFiscalPeriod(periodId: string) {
  return rpc("unlock_fiscal_period", { p_period_id: periodId });
}

export function closeFiscalPeriod(periodId: string) {
  return rpc("close_fiscal_period", { p_period_id: periodId });
}

export function reopenFiscalPeriod(periodId: string) {
  return rpc("reopen_fiscal_period", { p_period_id: periodId });
}

export function postOpeningBalances(input: OpeningBalances) {
  assertBalancedJournal(input.lines);
  return rpc("post_opening_balances", {
    p_company_id: input.companyId,
    p_fiscal_year_id: input.fiscalYearId,
    p_journal_date: input.journalDate,
    p_lines: input.lines.map((line) => ({
      account_id: line.accountId,
      description: line.description ?? "Opening balance",
      debit: line.debit,
      credit: line.credit,
    })),
  });
}

export function generalLedger(args: {
  companyId: string;
  accountId?: string;
  from?: string;
  to?: string;
  fiscalYearId?: string;
  fiscalPeriodId?: string;
  journalNumber?: string;
  sourceType?: string;
}) {
  return rpc("general_ledger", {
    p_company_id: args.companyId,
    p_account_id: args.accountId || null,
    p_from: args.from ?? null,
    p_to: args.to ?? null,
    p_fiscal_year_id: args.fiscalYearId ?? null,
    p_fiscal_period_id: args.fiscalPeriodId ?? null,
    p_journal_number: args.journalNumber ?? null,
    p_source_type: args.sourceType ?? null,
  });
}

export function trialBalance(args: {
  companyId: string;
  asOf?: string;
  fiscalPeriodId?: string;
  comparePeriodId?: string;
}) {
  return rpc("trial_balance", {
    p_company_id: args.companyId,
    p_as_of: args.asOf ?? null,
    p_fiscal_period_id: args.fiscalPeriodId ?? null,
    p_compare_period_id: args.comparePeriodId ?? null,
  });
}
