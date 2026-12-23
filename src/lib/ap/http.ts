import { NextResponse } from "next/server";

const safeMessages: Record<string, { outcome: string; error: string; status: number }> = {
  "authentication required": { outcome: "permission_denied", error: "Authentication required", status: 401 },
  "permission denied": { outcome: "permission_denied", error: "Permission denied", status: 403 },
  "not found": { outcome: "not_found", error: "Record not found", status: 404 },
  "idempotency conflict": { outcome: "conflict", error: "The request conflicts with an earlier request", status: 409 },
  "already posted": { outcome: "conflict", error: "The document is already posted", status: 409 },
  "already reversed": { outcome: "conflict", error: "The document is already reversed", status: 409 },
};

export function apFailure(error: unknown) {
  const message = error instanceof Error ? error.message : "";
  console.error("AP request failed", message);

  if (message === "authentication required") {
    return NextResponse.json({ outcome: "permission_denied", error: "Authentication required" }, { status: 401 });
  }
  if (message.startsWith("permission denied")) {
    return NextResponse.json({ outcome: "permission_denied", error: "Permission denied" }, { status: 403 });
  }
  if (message.includes("not found")) {
    return NextResponse.json({ outcome: "not_found", error: "Record not found" }, { status: 404 });
  }
  if (message.includes("idempotency conflict") || message.includes("already posted") || message.includes("already reversed")) {
    const mapped = message.includes("idempotency conflict")
      ? safeMessages["idempotency conflict"]
      : message.includes("already reversed")
        ? safeMessages["already reversed"]
        : safeMessages["already posted"];
    return NextResponse.json({ outcome: mapped?.outcome, error: mapped?.error }, { status: mapped?.status ?? 409 });
  }
  if (/relation |column |constraint |syntax |violates /i.test(message)) {
    return NextResponse.json({ outcome: "internal_error", error: "The request could not be completed" }, { status: 500 });
  }
  if (
    message.includes("exceeds")
    || message.includes("does not belong")
    || message.includes("does not match")
    || message.includes("does not equal")
    || message.includes("must ")
    || message.includes("cannot ")
    || message.includes("is invalid")
    || message.includes("required")
    || message.includes("only a ")
    || message.includes("only an ")
    || message.includes("not open")
    || message.includes("not active")
    || message.includes("credit limit")
    || message.includes("tax amount")
    || message.includes("price mode")
  ) {
    return NextResponse.json({ outcome: "validation_error", error: "The request failed a business rule" }, { status: 422 });
  }
  return NextResponse.json({ outcome: "internal_error", error: "The request could not be completed" }, { status: 500 });
}

export function apOutcomeStatus(outcome: string | undefined): number {
  if (outcome === "created") return 201;
  if (outcome === "posted" || outcome === "replayed" || outcome === "linked" || outcome === "updated" || outcome === "reversed") return 200;
  if (outcome === "not_found") return 404;
  if (outcome === "conflict") return 409;
  if (outcome === "rejected" || outcome === "validation_error") return 422;
  if (outcome === "permission_denied") return 403;
  if (outcome === "internal_error") return 500;
  return 200;
}
