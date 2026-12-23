import { describe, expect, it, vi } from "vitest";

import { apFailure } from "@/lib/ap/http";

describe("AP error mapping", () => {
  it("does not return database text for a permission failure", async () => {
    const spy = vi.spyOn(console, "error").mockImplementation(() => undefined);
    const response = apFailure(new Error("permission denied: ap.bill.post"));
    const body = await response.json();
    expect(response.status).toBe(403);
    expect(body).toEqual({ outcome: "permission_denied", error: "Permission denied" });
    expect(JSON.stringify(body)).not.toContain("ap.bill.post");
    spy.mockRestore();
  });

  it("maps an unexpected database failure to a generic internal error", async () => {
    const spy = vi.spyOn(console, "error").mockImplementation(() => undefined);
    const response = apFailure(new Error('relation "supplier_bills" does not exist'));
    const body = await response.json();
    expect(response.status).toBe(500);
    expect(body.outcome).toBe("internal_error");
    expect(JSON.stringify(body)).not.toContain("supplier_bills");
    spy.mockRestore();
  });
});
