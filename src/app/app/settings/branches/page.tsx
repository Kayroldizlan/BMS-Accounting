import { redirect } from "next/navigation";

import { BranchForm } from "@/components/branch-form";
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

export default async function BranchesPage() {
  const session = await getSessionContext();
  if (!session?.activeCompany) redirect("/app/onboarding");

  const supabase = await createReadClient();
  const { data: branches } = await supabase
    .from("branches")
    .select("id, code, name, is_head_office, is_active")
    .eq("company_id", session.activeCompany.id)
    .order("code");

  return (
    <div className="space-y-6">
      <Card>
        <CardHeader>
          <CardTitle>Branches</CardTitle>
          <CardDescription>
            Branches belong to one company. Users without a branch restriction can
            work across every active branch.
          </CardDescription>
        </CardHeader>
        <CardContent>
          <Table>
            <TableHeader>
              <TableRow>
                <TableHead>Code</TableHead>
                <TableHead>Name</TableHead>
                <TableHead>Head office</TableHead>
                <TableHead>Status</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {(branches ?? []).map((branch) => (
                <TableRow key={branch.id}>
                  <TableCell>{branch.code}</TableCell>
                  <TableCell>{branch.name}</TableCell>
                  <TableCell>{branch.is_head_office ? "Yes" : "No"}</TableCell>
                  <TableCell>{branch.is_active ? "Active" : "Inactive"}</TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        </CardContent>
      </Card>
      {contextHasPermission(session, "branch.manage") ? (
        <Card>
          <CardHeader>
            <CardTitle>Add branch</CardTitle>
          </CardHeader>
          <CardContent>
            <BranchForm />
          </CardContent>
        </Card>
      ) : null}
    </div>
  );
}
