import { describe, expect, it } from "vitest";

import {
  fulfilmentHttpResponse,
  parseFulfilmentResult,
  parseReversalResult,
  reversalHttpResponse,
} from "@/lib/ar/fulfilment-response";

const fulfilmentId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const orderId = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";

describe("fulfilment API outcomes", () => {
  it("returns 201 for a created fulfilment", () => {
    const result = parseFulfilmentResult({
      outcome: "created",
      fulfilment_id: fulfilmentId,
      order_id: orderId,
      status: "posted",
      reason: null,
      new_key_permitted: false,
    });
    expect(fulfilmentHttpResponse(result)).toMatchObject({ status: 201, body: { outcome: "created", id: fulfilmentId } });
  });

  it("returns 200 for an active idempotent replay", () => {
    const result = parseFulfilmentResult({
      outcome: "replayed",
      fulfilment_id: fulfilmentId,
      order_id: orderId,
      status: "posted",
      reason: null,
      new_key_permitted: false,
    });
    expect(fulfilmentHttpResponse(result).status).toBe(200);
  });

  it("returns 409 for a changed idempotent payload", () => {
    const result = parseFulfilmentResult({
      outcome: "conflict",
      fulfilment_id: fulfilmentId,
      order_id: orderId,
      status: "posted",
      reason: "fulfilment idempotency conflict",
      new_key_permitted: true,
    });
    expect(fulfilmentHttpResponse(result)).toMatchObject({
      status: 409,
      body: { outcome: "conflict", fulfilmentId, newKeyPermitted: true },
    });
  });

  it("returns 409 for a reversed fulfilment replay", () => {
    const result = parseFulfilmentResult({
      outcome: "reversed",
      fulfilment_id: fulfilmentId,
      order_id: orderId,
      status: "reversed",
      reason: "fulfilment idempotency key belongs to a reversed fulfilment",
      new_key_permitted: true,
    });
    expect(fulfilmentHttpResponse(result)).toMatchObject({
      status: 409,
      body: {
        outcome: "reversed",
        fulfilmentId,
        status: "reversed",
        newKeyPermitted: true,
      },
    });
  });
});

describe("fulfilment reversal API outcomes", () => {
  it("returns 404 when the fulfilment is not visible for this order", () => {
    const result = parseReversalResult({
      outcome: "not_found",
      fulfilment_id: fulfilmentId,
      order_id: orderId,
      status: null,
      reason: "sales order or fulfilment not found",
    });
    expect(reversalHttpResponse(result).status).toBe(404);
  });

  it("returns 409 when the fulfilment belongs to another order", () => {
    const result = parseReversalResult({
      outcome: "wrong_order",
      fulfilment_id: fulfilmentId,
      order_id: orderId,
      status: "posted",
      reason: "fulfilment does not belong to this sales order",
    });
    expect(reversalHttpResponse(result).status).toBe(409);
  });

  it("returns 409 when the fulfilment is already reversed", () => {
    const result = parseReversalResult({
      outcome: "already_reversed",
      fulfilment_id: fulfilmentId,
      order_id: orderId,
      status: "reversed",
      reason: "only a posted fulfilment can be reversed",
    });
    expect(reversalHttpResponse(result).status).toBe(409);
  });
});
