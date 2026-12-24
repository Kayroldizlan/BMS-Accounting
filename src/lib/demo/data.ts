import { DEMO_COMPANY_ID } from "@/lib/demo/auth";

type Row = Record<string, unknown>;

const COMPANY = DEMO_COMPANY_ID;

export const DEMO_TABLES: Record<string, Row[]> = {
  companies: [
    {
      id: COMPANY,
      legal_name: "Demo Trading Sdn Bhd",
      registration_no: "DEMO-0001",
      tin: "DEMO-TIN",
      base_currency: "MYR",
      fiscal_year_start_month: 4,
      timezone: "Asia/Kuala_Lumpur",
    },
  ],
  branches: [
    { id: "demo-branch", company_id: COMPANY, code: "HQ", name: "Demo Head Office", is_head_office: true },
  ],
  memberships: [
    {
      id: "demo-member",
      company_id: COMPANY,
      role_code: "viewer",
      status: "active",
      profiles: { full_name: "Demo Viewer" },
    },
  ],
  account_types: [
    { code: "asset", name: "Asset" },
    { code: "income", name: "Income" },
    { code: "expense", name: "Expense" },
  ],
  chart_of_accounts: [
    { id: "demo-acc-bank", company_id: COMPANY, code: "1100", name: "Demo Bank", account_type_code: "asset", is_active: true, is_postable: true },
    { id: "demo-acc-sales", company_id: COMPANY, code: "4000", name: "Demo Sales", account_type_code: "income", is_active: true, is_postable: true },
    { id: "demo-acc-exp", company_id: COMPANY, code: "5000", name: "Demo Expense", account_type_code: "expense", is_active: true, is_postable: true },
  ],
  fiscal_years: [
    { id: "demo-fy", company_id: COMPANY, label: "2026/27 Demo", starts_on: "2026-04-01", ends_on: "2027-03-31" },
  ],
  fiscal_periods: [
    { id: "demo-period", company_id: COMPANY, fiscal_year_id: "demo-fy", period_number: 9, starts_on: "2026-12-01", ends_on: "2026-12-31", status: "open" },
  ],
  customers: [
    { id: "demo-customer", company_id: COMPANY, customer_code: "DEMO-C001", name: "Demo Customer", status: "active", tin: null },
  ],
  suppliers: [
    { id: "demo-supplier", company_id: COMPANY, supplier_code: "DEMO-S001", registered_name: "Demo Supplier", status: "active" },
  ],
  products: [
    { id: "demo-product", company_id: COMPANY, sku: "DEMO-P001", name: "Demo Product", is_active: true },
  ],
  sales_invoices: [
    {
      id: "demo-invoice",
      company_id: COMPANY,
      invoice_number: "DEMO-INV-001",
      invoice_date: "2026-12-10",
      status: "posted",
      total: "1200.0000",
      outstanding_amount: "1200.0000",
    },
  ],
  sales_invoice_lines: [
    { id: "demo-invoice-line", company_id: COMPANY, invoice_id: "demo-invoice", line_number: 1, description: "Demo service", quantity: "1", unit_price: "1200.0000" },
  ],
  sales_orders: [
    { id: "demo-order", company_id: COMPANY, order_number: "DEMO-SO-001", order_date: "2026-12-08", status: "open" },
  ],
  sales_order_lines: [
    { id: "demo-order-line", company_id: COMPANY, order_id: "demo-order", line_number: 1, description: "Demo item", quantity: "2", fulfilled_quantity: "0", invoiced_quantity: "0" },
  ],
  sales_order_fulfilments: [],
  sales_quotations: [
    { id: "demo-quote", company_id: COMPANY, quotation_number: "DEMO-QT-001", quotation_date: "2026-12-01", status: "accepted", total: "1200.0000" },
  ],
  journal_entries: [
    {
      id: "demo-journal",
      company_id: COMPANY,
      journal_number: "DEMO-JV-001",
      journal_date: "2026-12-10",
      description: "Demo posted journal",
      status: "posted",
      source_type: "manual",
    },
  ],
  journal_lines: [
    { id: "demo-jl-1", company_id: COMPANY, journal_id: "demo-journal", line_number: 1, description: "Demo bank", debit: "1200.0000", credit: "0", account_id: "demo-acc-bank", chart_of_accounts: { code: "1100", name: "Demo Bank" } },
    { id: "demo-jl-2", company_id: COMPANY, journal_id: "demo-journal", line_number: 2, description: "Demo sales", debit: "0", credit: "1200.0000", account_id: "demo-acc-sales", chart_of_accounts: { code: "4000", name: "Demo Sales" } },
  ],
  purchase_requisitions: [
    { id: "demo-req", company_id: COMPANY, requisition_number: "DEMO-PR-001", requested_date: "2026-12-05", status: "approved", description: "Demo requisition", estimated_amount: "500.0000" },
  ],
  purchase_requisition_lines: [
    { id: "demo-req-line", company_id: COMPANY, requisition_id: "demo-req", line_number: 1, description: "Demo purchase", quantity: "1", converted_quantity: "0", estimated_unit_price: "500.0000" },
  ],
  purchase_orders: [
    { id: "demo-po", company_id: COMPANY, order_number: "DEMO-PO-001", order_date: "2026-12-06", status: "approved", total: "500.0000" },
  ],
  purchase_order_lines: [
    { id: "demo-po-line", company_id: COMPANY, purchase_order_id: "demo-po", line_number: 1, description: "Demo purchase", quantity: "1", received_quantity: "0" },
  ],
  supplier_bills: [
    { id: "demo-bill", company_id: COMPANY, bill_number: "DEMO-BILL-001", bill_date: "2026-12-12", status: "posted", total: "500.0000", outstanding_amount: "500.0000", supplier_id: "demo-supplier", currency: "MYR" },
  ],
  supplier_adjustments: [
    { id: "demo-credit", company_id: COMPANY, adjustment_number: "DEMO-SCN-001", adjustment_date: "2026-12-15", status: "posted", adjustment_type: "supplier_credit_note", total: "50.0000", outstanding_amount: "50.0000", supplier_id: "demo-supplier", currency: "MYR", bill_id: null },
  ],
  audit_events: [
    { id: "demo-audit", company_id: COMPANY, action: "demo.view", entity_type: "demo", created_at: "2026-12-24T00:00:00Z" },
  ],
  ops_settings: [
    { company_id: COMPANY, cash_account_id: "demo-acc-bank", bank_account_id: "demo-acc-bank" },
  ],
};

const READ_RPCS = new Set([
  "trial_balance",
  "general_ledger",
  "profit_and_loss",
  "balance_sheet",
  "cash_flow_statement",
  "ar_aging",
  "ap_aging",
  "ap_aging_detail",
  "customer_statement",
  "supplier_statement",
  "supplier_statement_summary",
  "ap_reconciliation",
]);

export function isDemoReadRpc(name: string): boolean {
  return READ_RPCS.has(name);
}

export function demoRpc(name: string): unknown[] {
  switch (name) {
    case "trial_balance":
      return [
        { account_code: "1100", account_name: "Demo Bank", closing_debit: "1200.0000", closing_credit: "0" },
        { account_code: "4000", account_name: "Demo Sales", closing_debit: "0", closing_credit: "1200.0000" },
      ];
    case "general_ledger":
      return [
        { account_code: "1100", account_name: "Demo Bank", journal_date: "2026-12-10", journal_number: "DEMO-JV-001", debit: "1200.0000", credit: "0", closing_balance: "1200.0000" },
        { account_code: "4000", account_name: "Demo Sales", journal_date: "2026-12-10", journal_number: "DEMO-JV-001", debit: "0", credit: "1200.0000", closing_balance: "-1200.0000" },
      ];
    case "profit_and_loss":
      return [{ account_code: "4000", account_name: "Demo Sales", category: "income", amount: "1200.0000" }];
    case "balance_sheet":
      return [{ account_code: "1100", account_name: "Demo Bank", category: "asset", amount: "1200.0000" }];
    case "cash_flow_statement":
      return [{ account_code: "1100", account_name: "Demo Bank", category: "operating", amount: "1200.0000" }];
    case "ar_aging":
      return [{ customer_code: "DEMO-C001", current_amount: "1200.0000", days_1_30: "0", days_31_60: "0", days_61_90: "0", days_over_90: "0", total_outstanding: "1200.0000", functional_outstanding: "1200.0000" }];
    case "ap_aging":
    case "ap_aging_detail":
      return [{ supplier_code: "DEMO-S001", gross_outstanding: "500.0000", unallocated_credits: "50.0000", net_ap_exposure: "450.0000", functional_outstanding: "450.0000", total_outstanding: "500.0000" }];
    default:
      return [];
  }
}
