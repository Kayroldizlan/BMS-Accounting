import { describe, expect, it } from "vitest";

import { draftJournalSchema } from "@/lib/accounting/schemas";

describe("journal payload validation", () => {
  it("rejects a line with both debit and credit", () => {
    const result = draftJournalSchema.safeParse({
      companyId: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
      journalDate: "2026-04-10",
      description: "Invalid",
      lines: [
        {
          accountId: "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb",
          debit: "10.0000",
          credit: "10.0000",
        },
        {
          accountId: "cccccccc-cccc-cccc-cccc-cccccccccccc",
          debit: "0",
          credit: "10.0000",
        },
      ],
    });
    expect(result.success).toBe(false);
  });
});
