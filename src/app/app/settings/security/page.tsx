import { redirect } from "next/navigation";

import {
  Card,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle,
} from "@/components/ui/card";
import { contextHasPermission, getSessionContext } from "@/lib/auth/session";
import { createReadClient } from "@/lib/supabase/read";

export default async function SecurityPage() {
  const session = await getSessionContext();
  if (!session?.activeCompany) redirect("/app/onboarding");

  const canReadAudit = contextHasPermission(session, "audit.read");
  const supabase = await createReadClient();
  const { data: events } = canReadAudit
    ? await supabase
        .from("audit_events")
        .select("id, action, entity_type, created_at")
        .eq("company_id", session.activeCompany.id)
        .order("created_at", { ascending: false })
        .limit(20)
    : { data: [] };

  return (
    <div className="space-y-6">
      <Card>
        <CardHeader>
          <CardTitle>Security</CardTitle>
          <CardDescription>
            Service-role keys and MyInvois secrets are server-only. Audit rows
            cannot be edited or deleted.
          </CardDescription>
        </CardHeader>
        <CardContent className="space-y-2 text-sm text-muted-foreground">
          <p>Browser clients use the Supabase publishable key and row-level security.</p>
          <p>Sandbox and production MyInvois credentials are stored separately.</p>
          <p>e-Invoice validation status stays separate from accounting posting.</p>
        </CardContent>
      </Card>
      <Card>
        <CardHeader>
          <CardTitle>Audit history</CardTitle>
          <CardDescription>
            {canReadAudit
              ? "Latest company events."
              : "Your role cannot read audit history."}
          </CardDescription>
        </CardHeader>
        <CardContent className="space-y-2 text-sm">
          {(events ?? []).length === 0 ? (
            <p className="text-muted-foreground">No audit events to show.</p>
          ) : (
            (events ?? []).map((event) => (
              <p key={event.id}>
                {event.created_at} · {event.action} · {event.entity_type}
              </p>
            ))
          )}
        </CardContent>
      </Card>
    </div>
  );
}
