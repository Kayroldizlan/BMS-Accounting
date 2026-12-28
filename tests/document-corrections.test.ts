import { existsSync, readFileSync } from "node:fs";
import { afterEach, describe, expect, it, vi } from "vitest";

import {
  CORRECTION_RULES,
  correctionActionFor,
  correctionTarget,
  friendlyAccountingError,
  journalSourcePath,
  parseCorrectionInput,
  type CorrectableDocument,
} from "@/lib/accounting/corrections";
import { PERMISSIONS, ROLE_PERMISSIONS, type Role } from "@/lib/auth/permissions";
import { isLocalDemoAuthEnabled } from "@/lib/demo/auth";
import { assertNoPublicSecrets } from "@/lib/env";
import { todayIso } from "@/lib/workspace/format";

const ID = "11111111-2222-4333-8444-555555555555";
const types = Object.keys(CORRECTION_RULES) as CorrectableDocument[];
const can = (role: Role) => (permission: string) => (ROLE_PERMISSIONS[role] as readonly string[]).includes(permission);
const sql = readFileSync("supabase/migrations/202612280028_document_corrections.sql", "utf8");

afterEach(() => {
  vi.unstubAllEnvs();
  vi.useRealTimers();
});

describe("document corrections", () => {
  it("offers cancel for drafts and reverse for posted records", () => {
    for (const type of types) {
      expect(correctionActionFor(type, "posted", can("accountant"))).toBe("reverse");
      expect(correctionActionFor(type, "draft", can("owner"))).toBe(CORRECTION_RULES[type].cancel ? "cancel" : null);
      for (const status of ["cancelled", "reversed", "disposed"]) {
        expect(correctionActionFor(type, status, can("owner"))).toBeNull();
      }
    }
  });

  it("keeps reversal away from bookkeeper, auditor, and viewer", () => {
    for (const type of types) {
      for (const role of ["bookkeeper", "auditor", "viewer"] as const) {
        expect(correctionActionFor(type, "posted", can(role))).toBeNull();
      }
      expect(correctionActionFor(type, "draft", can("auditor"))).toBeNull();
    }
    expect(correctionActionFor("expense", "draft", can("bookkeeper"))).toBe("cancel");
    expect(correctionActionFor("sales_credit_note", "draft", can("bookkeeper"))).toBe("cancel");
    expect(correctionActionFor("cash_transfer", "draft", can("bookkeeper"))).toBeNull();
  });

  it("matches the permissions enforced by correct_document", () => {
    for (const type of types) {
      const rule = CORRECTION_RULES[type];
      const branch = (sql.split("CASE p_document_type")[1] ?? "").split(`WHEN '${type}' THEN`)[1]?.split("WHEN '")[0] ?? "";
      expect(branch).not.toBe("");
      if (rule.cancel) expect(branch).toContain(`v_cancel_perm := '${rule.cancel}'`);
      expect(PERMISSIONS).toContain(rule.reverse);
      expect(existsSync(`src/app${rule.path}/page.tsx`)).toBe(true);
    }
    expect(sql).toContain("v_reverse_perm text := 'ops.reverse'");
    expect(sql).toContain("v_reverse_perm := 'ar.credit_note.reverse'");
  });

  it("validates correction input", () => {
    const target = correctionTarget("expense", ID, "reverse");
    expect(parseCorrectionInput({ target, date: "2026-12-28", reason: "  salah akaun " })).toEqual({
      type: "expense",
      id: ID,
      action: "reverse",
      permission: "ops.reverse",
      date: "2026-12-28",
      reason: "salah akaun",
    });
    expect(() => parseCorrectionInput({ target: "", date: "2026-12-28", reason: "x" })).toThrow("Pilih rekod");
    expect(() => parseCorrectionInput({ target: `toString:${ID}:reverse`, date: "2026-12-28", reason: "x" })).toThrow("Pilih rekod");
    expect(() => parseCorrectionInput({ target: `stock_movement:${ID}:cancel`, date: "2026-12-28", reason: "x" })).toThrow("tidak boleh dibatalkan");
    expect(() => parseCorrectionInput({ target, date: "2026-12-28", reason: " " })).toThrow("Sebab");
    expect(() => parseCorrectionInput({ target, date: "2026-12-28", reason: "x".repeat(501) })).toThrow("500");
    expect(() => parseCorrectionInput({ target, date: "2026-02-30", reason: "x" })).toThrow("Tarikh");
  });

  it("translates backend errors", () => {
    expect(friendlyAccountingError("document is already corrected")).toContain("sudah");
    expect(friendlyAccountingError("cannot post into a locked or closed period")).toContain("dikunci");
    expect(friendlyAccountingError("permission denied: ops.reverse")).toContain("kebenaran");
    expect(friendlyAccountingError("a credit note queued or submitted to MyInvois cannot be reversed")).toContain("MyInvois");
    expect(friendlyAccountingError("something else")).toBe("something else");
  });

  it("links system journals to existing source pages", () => {
    for (const source of ["sales_invoice", "sales_credit_note", "expense", "payment_voucher", "cash_sale", "fixed_asset", "loan_event", "daily_close", "supplier_bill"]) {
      const path = journalSourcePath(source);
      expect(path).not.toBeNull();
      expect(existsSync(`src/app${path}/page.tsx`)).toBe(true);
    }
    expect(journalSourcePath("manual")).toBeNull();
    expect(journalSourcePath("reversal")).toBeNull();
  });
});

describe("workspace defaults", () => {
  it("uses the Malaysian date", () => {
    vi.useFakeTimers();
    vi.setSystemTime(new Date("2026-12-27T17:00:00Z"));
    expect(todayIso()).toBe("2026-12-28");
  });

  it("rejects secret keys in the public Supabase setting", () => {
    const jwt = (role: string) => `x.${Buffer.from(JSON.stringify({ role })).toString("base64url")}.y`;
    expect(() => assertNoPublicSecrets({ NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY: "sb_secret_x" })).toThrow("secret key");
    expect(() => assertNoPublicSecrets({ NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY: jwt("service_role") })).toThrow("secret key");
    expect(() => assertNoPublicSecrets({ NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY: jwt("anon") })).not.toThrow();
    expect(() => assertNoPublicSecrets({ NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY: "sb_publishable_x" })).not.toThrow();
  });

  it("enables demo auth only in development", () => {
    vi.stubEnv("LOCAL_DEMO_AUTH", "true");
    vi.stubEnv("NODE_ENV", "production");
    expect(isLocalDemoAuthEnabled()).toBe(false);
    vi.stubEnv("NODE_ENV", "development");
    expect(isLocalDemoAuthEnabled()).toBe(true);
    vi.stubEnv("LOCAL_DEMO_AUTH", "1");
    expect(isLocalDemoAuthEnabled()).toBe(false);
  });
});
