import { redirect } from "next/navigation";

import {
  Card,
  CardContent,
  CardDescription,
  CardHeader,
  CardTitle,
} from "@/components/ui/card";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import { contextHasPermission, getSessionContext } from "@/lib/auth/session";
import { createReadClient } from "@/lib/supabase/read";

export default async function MembersPage() {
  const session = await getSessionContext();
  if (!session?.activeCompany) redirect("/app/onboarding");
  if (!contextHasPermission(session, "member.read")) {
    return <p>You do not have permission to view members.</p>;
  }

  const supabase = await createReadClient();
  const { data: members } = await supabase
    .from("memberships")
    .select("id, role_code, status, profiles(full_name)")
    .eq("company_id", session.activeCompany.id)
    .order("created_at");

  return (
    <Card>
      <CardHeader>
        <CardTitle>Members</CardTitle>
        <CardDescription>
          Invitations are permission-checked on the server. Phase 0 lists current
          memberships. Invitation delivery is scheduled after this review.
        </CardDescription>
      </CardHeader>
      <CardContent>
        <Table>
          <TableHeader>
            <TableRow>
              <TableHead>Name</TableHead>
              <TableHead>Role</TableHead>
              <TableHead>Status</TableHead>
            </TableRow>
          </TableHeader>
          <TableBody>
            {(members ?? []).map((member) => {
              const profile = member.profiles as
                | { full_name: string }
                | { full_name: string }[]
                | null;
              const name = Array.isArray(profile)
                ? profile[0]?.full_name
                : profile?.full_name;
              return (
                <TableRow key={member.id}>
                  <TableCell>{name || "Unnamed user"}</TableCell>
                  <TableCell>{member.role_code}</TableCell>
                  <TableCell>{member.status}</TableCell>
                </TableRow>
              );
            })}
          </TableBody>
        </Table>
      </CardContent>
    </Card>
  );
}
