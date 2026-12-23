export function apOutcomeStatus(outcome: string | undefined): number {
  if (outcome === "created") return 201;
  if (outcome === "posted" || outcome === "replayed" || outcome === "linked") return 200;
  if (outcome === "not_found") return 404;
  if (outcome === "conflict") return 409;
  if (outcome === "rejected") return 422;
  return 200;
}
