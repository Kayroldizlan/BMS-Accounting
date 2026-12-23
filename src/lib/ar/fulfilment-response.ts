export type FulfilmentOutcome = "created" | "replayed" | "conflict" | "reversed";

export type FulfilmentResult = {
  outcome: FulfilmentOutcome;
  fulfilmentId: string;
  orderId: string;
  status: string | null;
  reason: string | null;
  newKeyPermitted: boolean;
};

export type ReversalOutcome = "reversed" | "not_found" | "wrong_order" | "already_reversed" | "blocked";

export type ReversalResult = {
  outcome: ReversalOutcome;
  fulfilmentId: string;
  orderId: string;
  status: string | null;
  reason: string | null;
};

function text(value: unknown): string | null {
  return typeof value === "string" && value.length > 0 ? value : null;
}

export function parseFulfilmentResult(value: unknown): FulfilmentResult {
  if (!value || typeof value !== "object") {
    throw new Error("Fulfilment result is invalid");
  }
  const row = value as Record<string, unknown>;
  const outcome = row.outcome;
  if (outcome !== "created" && outcome !== "replayed" && outcome !== "conflict" && outcome !== "reversed") {
    throw new Error("Fulfilment result is invalid");
  }
  const fulfilmentId = text(row.fulfilment_id);
  const orderId = text(row.order_id);
  if (!fulfilmentId || !orderId) {
    throw new Error("Fulfilment result is invalid");
  }
  return {
    outcome,
    fulfilmentId,
    orderId,
    status: text(row.status),
    reason: text(row.reason),
    newKeyPermitted: row.new_key_permitted === true,
  };
}

export function fulfilmentHttpResponse(result: FulfilmentResult): { status: number; body: Record<string, unknown> } {
  if (result.outcome === "created") {
    return {
      status: 201,
      body: { outcome: "created", id: result.fulfilmentId, orderId: result.orderId, status: result.status },
    };
  }
  if (result.outcome === "replayed") {
    return {
      status: 200,
      body: { outcome: "replayed", id: result.fulfilmentId, orderId: result.orderId, status: result.status },
    };
  }
  return {
    status: 409,
    body: {
      outcome: result.outcome,
      error: result.reason,
      fulfilmentId: result.fulfilmentId,
      orderId: result.orderId,
      status: result.status,
      newKeyPermitted: result.newKeyPermitted,
    },
  };
}

export function parseReversalResult(value: unknown): ReversalResult {
  if (!value || typeof value !== "object") {
    throw new Error("Fulfilment reversal result is invalid");
  }
  const row = value as Record<string, unknown>;
  const outcome = row.outcome;
  if (
    outcome !== "reversed" &&
    outcome !== "not_found" &&
    outcome !== "wrong_order" &&
    outcome !== "already_reversed" &&
    outcome !== "blocked"
  ) {
    throw new Error("Fulfilment reversal result is invalid");
  }
  return {
    outcome,
    fulfilmentId: text(row.fulfilment_id) ?? "",
    orderId: text(row.order_id) ?? "",
    status: text(row.status),
    reason: text(row.reason),
  };
}

export function reversalHttpResponse(result: ReversalResult): { status: number; body: Record<string, unknown> } {
  if (result.outcome === "reversed") {
    return {
      status: 200,
      body: { outcome: "reversed", id: result.fulfilmentId, orderId: result.orderId, status: "reversed" },
    };
  }
  if (result.outcome === "not_found") {
    return { status: 404, body: { outcome: "not_found", error: result.reason } };
  }
  return {
    status: 409,
    body: {
      outcome: result.outcome,
      error: result.reason,
      fulfilmentId: result.fulfilmentId,
      orderId: result.orderId,
      status: result.status,
    },
  };
}
