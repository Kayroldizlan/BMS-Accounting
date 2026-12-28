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
import { PERMISSIONS, ROLE_PERMISSIONS, ROLES } from "@/lib/auth/permissions";
import { getSessionContext } from "@/lib/auth/session";
import { createReadClient } from "@/lib/supabase/read";

export default async function RolesPage() {
  const session = await getSessionContext();
  if (!session?.activeCompany) redirect("/app/onboarding");

  const supabase = await createReadClient();
  const { data: grants } = await supabase.from("role_permissions").select("role_code, permission_code");
  const fromDatabase = Boolean(grants && grants.length > 0);
  const granted = new Set(
    fromDatabase
      ? (grants ?? []).map((grant) => `${grant.role_code}:${grant.permission_code}`)
      : ROLES.flatMap((role) => ROLE_PERMISSIONS[role].map((permission) => `${role}:${permission}`)),
  );
  const permissions: string[] = fromDatabase
    ? [...new Set((grants ?? []).map((grant) => String(grant.permission_code)))].sort()
    : [...PERMISSIONS];

  return (
    <Card>
      <CardHeader>
        <CardTitle>Roles and permissions</CardTitle>
        <CardDescription>
          {fromDatabase
            ? "Grants read from the database and enforced by row-level security."
            : "Static fallback matrix. AP and operations permissions are not shown here."}
        </CardDescription>
      </CardHeader>
      <CardContent className="overflow-x-auto">
        <Table>
          <TableHeader>
            <TableRow>
              <TableHead>Permission</TableHead>
              {ROLES.map((role) => (
                <TableHead key={role}>{role}</TableHead>
              ))}
            </TableRow>
          </TableHeader>
          <TableBody>
            {permissions.map((permission) => (
              <TableRow key={permission}>
                <TableCell className="font-medium">{permission}</TableCell>
                {ROLES.map((role) => (
                  <TableCell key={role}>
                    {granted.has(`${role}:${permission}`) ? "Yes" : "—"}
                  </TableCell>
                ))}
              </TableRow>
            ))}
          </TableBody>
        </Table>
      </CardContent>
    </Card>
  );
}
