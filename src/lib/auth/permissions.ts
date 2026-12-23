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
  "account.read",
  "account.manage",
  "period.read",
  "period.lock",
  "period.close",
  "period.reopen",
  "journal.read",
  "journal.draft",
  "journal.post",
  "journal.reverse",
  "report.read",
  "opening_balance.post",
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
    "account.read",
    "account.manage",
    "period.read",
    "period.lock",
    "period.close",
    "journal.read",
    "journal.draft",
    "journal.post",
    "journal.reverse",
    "report.read",
    "opening_balance.post",
    "einvoice.read",
    "einvoice.submit",
    "einvoice.cancel",
  ],
  bookkeeper: [
    "company.read",
    "branch.read",
    "member.read",
    "role.read",
    "account.read",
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
    "account.read",
    "period.read",
    "journal.read",
    "report.read",
    "einvoice.read",
  ],
  viewer: ["company.read", "branch.read", "account.read", "report.read"],
};

export function roleHasPermission(role: Role, permission: Permission): boolean {
  return ROLE_PERMISSIONS[role].includes(permission);
}
