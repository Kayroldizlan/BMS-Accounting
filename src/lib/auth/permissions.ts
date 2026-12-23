export const PERMISSIONS = [
  "company.read",
  "company.manage",
  "branch.read",
  "branch.manage",
  "member.read",
  "member.manage",
  "role.read",
  "audit.read",
  "settings.manage",
  "period.read",
  "period.lock",
  "journal.read",
  "journal.draft",
  "journal.post",
  "journal.reverse",
  "report.read",
  "einvoice.read",
  "einvoice.submit",
  "einvoice.cancel",
] as const;

export type Permission = (typeof PERMISSIONS)[number];

export const ROLES = [
  "owner",
  "admin",
  "accountant",
  "bookkeeper",
  "auditor",
  "viewer",
] as const;

export type Role = (typeof ROLES)[number];

export const ROLE_PERMISSIONS: Record<Role, readonly Permission[]> = {
  owner: PERMISSIONS,
  admin: PERMISSIONS,
  accountant: [
    "company.read",
    "branch.read",
    "member.read",
    "role.read",
    "audit.read",
    "period.read",
    "period.lock",
    "journal.read",
    "journal.draft",
    "journal.post",
    "journal.reverse",
    "report.read",
    "einvoice.read",
    "einvoice.submit",
    "einvoice.cancel",
  ],
  bookkeeper: [
    "company.read",
    "branch.read",
    "member.read",
    "role.read",
    "period.read",
    "journal.read",
    "journal.draft",
    "report.read",
    "einvoice.read",
  ],
  auditor: [
    "company.read",
    "branch.read",
    "member.read",
    "role.read",
    "audit.read",
    "period.read",
    "journal.read",
    "report.read",
    "einvoice.read",
  ],
  viewer: ["company.read", "branch.read", "report.read"],
};

export function roleHasPermission(role: Role, permission: Permission): boolean {
  return ROLE_PERMISSIONS[role].includes(permission);
}
