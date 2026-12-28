import type { MessageKey } from "@/lib/i18n/messages";

export type NavItem = {
  href: string;
  label: MessageKey;
  permission?: string;
};

export type NavGroup = {
  label: MessageKey;
  items: NavItem[];
};

export const NAV_GROUPS: NavGroup[] = [
  {
    label: "overview",
    items: [{ href: "/app", label: "dashboard" }],
  },
  {
    label: "sales",
    items: [
      { href: "/app/sales", label: "sales", permission: "ar.invoice.create" },
      { href: "/app/sales/cash", label: "cashSales", permission: "ops.cash_sale.post" },
      { href: "/app/sales/quotations", label: "quotations", permission: "ar.quotation.create" },
      { href: "/app/sales/orders", label: "salesOrders", permission: "ar.order.create" },
      { href: "/app/sales/invoices", label: "invoices", permission: "ar.invoice.create" },
      { href: "/app/sales/credit-notes", label: "creditNotes", permission: "ar.credit_note.create" },
      { href: "/app/sales/debit-notes", label: "debitNotes", permission: "ar.debit_note.create" },
      { href: "/app/receipts", label: "receipts", permission: "ar.receipt.create" },
      { href: "/app/customers", label: "customers", permission: "ar.customer.read" },
    ],
  },
  {
    label: "receivables",
    items: [
      { href: "/app/receivables", label: "receivables", permission: "ar.statement.read" },
      { href: "/app/receivables/statements", label: "statements", permission: "ar.statement.read" },
      { href: "/app/receivables/aging", label: "aging", permission: "ar.aging.read" },
    ],
  },
  {
    label: "purchases",
    items: [
      { href: "/app/purchases", label: "purchases", permission: "ap.po.create" },
      { href: "/app/purchases/requisitions", label: "requisitions", permission: "ap.requisition.create" },
      { href: "/app/purchases/orders", label: "purchaseOrders", permission: "ap.po.create" },
      { href: "/app/purchases/receipts", label: "goodsReceipts", permission: "ap.grn.create" },
      { href: "/app/purchases/bills", label: "bills", permission: "ap.bill.create" },
      { href: "/app/purchases/adjustments", label: "adjustments", permission: "ap.adjustment.create" },
      { href: "/app/purchases/payments", label: "payments", permission: "ap.payment.create" },
      { href: "/app/suppliers", label: "suppliers", permission: "ap.supplier.read" },
    ],
  },
  {
    label: "payables",
    items: [
      { href: "/app/payables", label: "payables", permission: "ap.report.read" },
      { href: "/app/payables/statements", label: "statements", permission: "ap.report.read" },
      { href: "/app/payables/aging", label: "aging", permission: "ap.report.read" },
    ],
  },
  {
    label: "cashBank",
    items: [
      { href: "/app/expenses", label: "expenses", permission: "ops.expense.create" },
      { href: "/app/vouchers", label: "vouchers", permission: "ops.expense.create" },
      { href: "/app/cash", label: "cashBank", permission: "report.read" },
      { href: "/app/transfers", label: "transfers", permission: "ops.transfer.post" },
      { href: "/app/reconciliation", label: "reconciliation", permission: "ops.reconcile" },
      { href: "/app/daily-close", label: "dailyClose", permission: "ops.daily_close" },
    ],
  },
  {
    label: "inventory",
    items: [
      { href: "/app/inventory", label: "inventory", permission: "inventory.read" },
      { href: "/app/inventory/products", label: "products", permission: "inventory.read" },
      { href: "/app/inventory/stock", label: "stock", permission: "inventory.read" },
      { href: "/app/documents", label: "documents", permission: "journal.read" },
    ],
  },
  {
    label: "assets",
    items: [
      { href: "/app/assets", label: "assets", permission: "ops.asset.manage" },
      { href: "/app/equity", label: "equity", permission: "ops.equity.post" },
    ],
  },
  {
    label: "reports",
    items: [
      { href: "/app/reports", label: "reports", permission: "report.read" },
      { href: "/app/reports/profit-loss", label: "profitLoss", permission: "report.read" },
      { href: "/app/reports/trial-balance", label: "trialBalance", permission: "report.read" },
      { href: "/app/reports/balance-sheet", label: "balanceSheet", permission: "report.read" },
      { href: "/app/journals", label: "journals", permission: "journal.read" },
      { href: "/app/opening-balances", label: "openingBalances", permission: "opening_balance.post" },
      { href: "/app/reports/ledger", label: "ledger", permission: "report.read" },
      { href: "/app/reports/cash-flow", label: "cashFlow", permission: "report.read" },
      { href: "/app/reports/cash-book", label: "cashBook", permission: "report.read" },
      { href: "/app/reports/e-filing", label: "eFiling", permission: "report.read" },
    ],
  },
  {
    label: "settings",
    items: [
      { href: "/app/settings/company", label: "company", permission: "company.read" },
      { href: "/app/settings/branches", label: "branches", permission: "branch.read" },
      { href: "/app/settings/accounts", label: "accounts", permission: "account.read" },
      { href: "/app/settings/fiscal-years", label: "fiscalYears", permission: "period.read" },
      { href: "/app/settings/mappings", label: "mappings", permission: "settings.manage" },
      { href: "/app/master-data", label: "masterData", permission: "company.read" },
      { href: "/app/staff", label: "staff", permission: "member.read" },
      { href: "/app/settings/members", label: "members", permission: "member.read" },
      { href: "/app/settings/roles", label: "roles", permission: "role.read" },
      { href: "/app/settings/security", label: "security" },
      { href: "/app/settings/myinvois", label: "myinvois", permission: "einvoice.read" },
      { href: "/app/import", label: "importData", permission: "ar.customer.create" },
      { href: "/app/subscription", label: "subscription" },
      { href: "/app/addons", label: "addons" },
    ],
  },
];

export function visibleNavGroups(permissions: readonly string[], demo = false): NavGroup[] {
  return NAV_GROUPS.map((group) => ({
    ...group,
    items: group.items.filter((item) => demo || !item.permission || permissions.includes(item.permission)),
  })).filter((group) => group.items.length > 0);
}
