import { Badge } from "@/components/ui/badge";

export function StatusBadge({ status }: { status: string | null | undefined }) {
  const value = status ?? "—";
  const tone =
    value === "posted" || value === "accepted" || value === "approved" || value === "active"
      ? "default"
      : value === "draft" || value === "open"
        ? "secondary"
        : "outline";
  return <Badge variant={tone}>{value}</Badge>;
}
