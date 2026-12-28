import assert from "node:assert/strict";
import { randomBytes } from "node:crypto";
import fs from "node:fs";
import path from "node:path";

import { createClient } from "@supabase/supabase-js";
import { chromium } from "playwright-core";

const ROLES = ["owner", "admin", "accountant", "bookkeeper", "auditor", "viewer"];
const DENIED_PAGE = "Anda tidak mempunyai kebenaran untuk halaman ini.";
const DENIED_ACTION = "Anda tidak mempunyai kebenaran untuk tindakan ini.";

const client = (url, key) => createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false } });

async function rpc(db, name, args) {
  const { data, error } = await db.rpc(name, args);
  if (error) throw new Error(`${name}: ${error.message}`);
  return data;
}

async function rows(query) {
  const { data, error } = await query;
  if (error) throw new Error(error.message);
  return data;
}

function launchBrowser() {
  const executablePath = process.env.E2E_CHROME_PATH;
  return chromium.launch(executablePath ? { executablePath } : { channel: process.env.E2E_BROWSER_CHANNEL ?? "chrome" });
}

function actionIds(root) {
  const manifest = JSON.parse(fs.readFileSync(path.join(root, ".next/server/server-reference-manifest.json"), "utf8"));
  const ids = new Map();
  for (const [id, entry] of Object.entries(manifest.node)) ids.set(entry.exportedName, id);
  return ids;
}

export async function runRoleTests({ root, appUrl, apiUrl, publishable, secret, cronSecret }) {
  assert.equal(new URL(apiUrl).hostname, "127.0.0.1");
  const admin = client(apiUrl, secret);
  const run = randomBytes(3).toString("hex");
  const password = randomBytes(18).toString("base64url");
  const users = {};
  for (const role of ROLES) {
    const email = `${role}-${run}@example.test`;
    const { data, error } = await admin.auth.admin.createUser({ email, password, email_confirm: true, user_metadata: { full_name: `E2E ${role}` } });
    if (error) throw new Error(`createUser ${role}: ${error.message}`);
    const db = client(apiUrl, publishable);
    const signIn = await db.auth.signInWithPassword({ email, password });
    if (signIn.error) throw new Error(`signIn ${role}: ${signIn.error.message}`);
    users[role] = { id: data.user.id, email, db };
  }
  const owner = users.owner.db;

  const today = new Intl.DateTimeFormat("en-CA", { timeZone: "Asia/Kuala_Lumpur" }).format(new Date());
  const year = Number(today.slice(0, 4)) - (Number(today.slice(5, 7)) < 4 ? 1 : 0);
  const company = await rpc(owner, "create_company", { p_legal_name: `E2E Company ${run}`, p_registration_no: "202001000001", p_tin: "C20000000001", p_branch_name: "HQ" });
  await rows(admin.from("memberships").insert(ROLES.slice(1).map((role) => ({ company_id: company, user_id: users[role].id, role_code: role, status: "active" }))));
  await rpc(owner, "create_fiscal_year", { p_company_id: company, p_start_year: year });
  await rpc(owner, "ensure_default_chart", { p_company_id: company });
  const accounts = Object.fromEntries((await rows(owner.from("chart_of_accounts").select("id, code").eq("company_id", company))).map((a) => [a.code, a.id]));
  const periods = await rows(owner.from("fiscal_periods").select("id, starts_on, ends_on").eq("company_id", company).order("starts_on"));
  const current = periods.find((p) => p.starts_on <= today && today <= p.ends_on);
  const other = periods.find((p) => p.id !== current.id);

  const customer = await rpc(owner, "create_customer", {
    p_company_id: company, p_code: "E2E1", p_name: "E2E Customer", p_customer_type: "business", p_residency: "local", p_tin: null,
    p_currency: "MYR", p_registration_no: null, p_sst_registration_no: null, p_email: null, p_phone: null,
    p_payment_term_id: null, p_tax_code_id: null, p_credit_limit: null,
  });
  await rpc(owner, "update_myinvois_company_profile", { p_company_id: company, p_profile: {
    tin: "C20000000001", registration_no: "202001000001", msic: "62010", activity: "Software", phone: "0312345678",
    address: "1 Test Road", city: "Kuala Lumpur", state: "14", postcode: "50000", classification: "022" } });
  await rpc(owner, "update_myinvois_customer_profile", { p_customer_id: customer, p_profile: {
    tin: "C11111111111", registration_no: "202001000002", phone: "0123456789", address: "2 Test Road", city: "Ipoh", state: "08", postcode: "30000" } });
  const invoice = () => rpc(owner, "create_sales_invoice", {
    p_company_id: company, p_customer_id: customer, p_invoice_date: today, p_due_date: today, p_currency: "MYR", p_exchange_rate: 1,
    p_price_mode: "exclusive", p_document_discount: 0, p_lines: [{ description: "E2E service", quantity: "1", unit_price: "100" }],
  });
  const postedInvoice = await invoice();
  await rpc(owner, "post_sales_invoice", { p_invoice_id: postedInvoice, p_credit_override: false, p_override_reason: null });
  const draftInvoice = await invoice();
  const journal = async (date, description) => {
    const [entry] = await rows(owner.from("journal_entries").insert({ company_id: company, journal_date: date, description, status: "draft", source_type: "manual" }).select("id"));
    await rows(owner.from("journal_lines").insert([
      { company_id: company, journal_id: entry.id, line_number: 1, account_id: accounts["6000"], description: "", debit: "10", credit: "0" },
      { company_id: company, journal_id: entry.id, line_number: 2, account_id: accounts["1000"], description: "", debit: "0", credit: "10" },
    ]));
    return entry.id;
  };
  const postedJournal = await journal(today, "E2E posted");
  await rpc(owner, "post_journal", { p_journal_id: postedJournal });
  const draftJournal = await journal(today, "E2E draft");
  const lockedJournal = await journal(other.starts_on, "E2E locked period");
  const expense = await rpc(owner, "create_expense", {
    p_company_id: company, p_date: today, p_payee: "E2E Payee", p_description: "E2E expense", p_amount: "5",
    p_method: "cash", p_expense_account_id: accounts["6000"], p_document_kind: "expense",
  });
  await rows(owner.from("tax_codes").insert({ company_id: company, code: "SST8", name: "Service tax", rate: 0.08 }));
  // Placeholder ciphertext only: the worker cannot decrypt it and never contacts LHDN.
  await rpc(admin, "store_myinvois_credentials", {
    p_company_id: company, p_environment: "sandbox", p_actor: users.owner.id, p_client_id: "placeholder", p_client_secret: "placeholder",
    p_certificate: "placeholder", p_private_key: "placeholder", p_expires_at: new Date(Date.now() + 86_400_000 * 30).toISOString(), p_subject: "E2E placeholder",
  });
  const submission = await rpc(owner, "queue_myinvois_submission", { p_company_id: company, p_source_type: "sales_invoice", p_source_id: postedInvoice, p_environment: "sandbox" });
  const [job] = await rpc(admin, "claim_myinvois_jobs", { p_environment: "sandbox", p_limit: 1, p_company_id: company });
  await rpc(admin, "finish_myinvois_job", { p_submission_id: submission, p_lease: job.lease_token, p_result: { status: "failed", error: "seeded failure" } });

  const grants = {};
  for (const row of await rows(admin.from("role_permissions").select("role_code, permission_code"))) (grants[row.role_code] ??= new Set()).add(row.permission_code);
  const navSource = fs.readFileSync(path.join(root, "src/lib/nav.ts"), "utf8");
  const nav = [...navSource.matchAll(/\{ href: "([^"]+)", label: "[^"]+"(?:, permission: "([^"]+)")? \}/g)].map(([, href, permission]) => ({ href, permission }));
  assert.ok(nav.length > 40, "navigation parsed");
  const ids = actionIds(root);

  const snapshot = async () => {
    const count = async (table) => (await admin.from(table).select("id", { count: "exact", head: true }).eq("company_id", company)).count;
    const one = async (table, id, column = "status") => (await rows(admin.from(table).select(column).eq("id", id)))[0][column];
    return JSON.stringify({
      invoice: await one("sales_invoices", draftInvoice),
      journal: await one("journal_entries", draftJournal),
      posted: await one("journal_entries", postedJournal),
      expense: await one("expenses", expense),
      period: await one("fiscal_periods", other.id),
      submission: await one("ar_myinvois_submissions", submission),
      customers: await count("customers"),
      journals: await count("journal_entries"),
      expenses: await count("expenses"),
      branches: await count("branches"),
      transfers: await count("cash_transfers"),
      years: await count("fiscal_years"),
      rejections: await count("myinvois_rejections"),
      members: await rows(admin.from("memberships").select("user_id, role_code, status").eq("company_id", company).order("user_id")),
    });
  };

  const browser = await launchBrowser();
  const failures = [];
  let revenue = "RM 100.00";
  const report = [];
  try {
    for (const role of ROLES) {
      const can = (permission) => grants[role].has(permission);
      const context = await browser.newContext({ baseURL: appUrl, viewport: { width: 1280, height: 900 } });
      const page = await context.newPage();
      const pageErrors = [];
      page.on("pageerror", (error) => pageErrors.push(error.message));
      let checks = 0;
      const check = async (label, work) => {
        checks += 1;
        try {
          await work();
        } catch (error) {
          failures.push(`${role}: ${label}: ${error.message.split("\n").slice(0, 4).join(" ")}`);
        }
      };
      const open = async (href) => {
        const response = await page.goto(href, { waitUntil: "load" });
        assert.ok(response && response.status() < 400, `${href} returned ${response?.status()}`);
        assert.ok(new URL(page.url()).pathname.startsWith("/app"), `${href} redirected to ${page.url()}`);
        await page.waitForFunction(() => {
          const main = document.querySelector("main");
          return main && main.innerText.trim() !== "" && !main.innerText.includes("Memuatkan…");
        });
        return page.locator("main").innerText();
      };
      const button = (name) => page.locator("main").getByRole("button", { name, exact: true });
      const expectButton = async (name, visible) => {
        const count = await button(name).count();
        assert.equal(count > 0, visible, `button "${name}" ${visible ? "missing" : "unexpectedly shown"}`);
      };
      const expectField = async (name, visible) => {
        const count = await page.locator(`main [name="${name}"]`).count();
        assert.equal(count > 0, visible, `field "${name}" ${visible ? "missing" : "unexpectedly shown"}`);
      };
      const api = async (method, href, data) => {
        const response = await context.request.fetch(href, { method, data, headers: { origin: appUrl } });
        return { status: response.status(), body: await response.text() };
      };
      const action = async (name, fields, { state = true, route = "/app" } = {}) => {
        const id = ids.get(name);
        assert.ok(id, `server action ${name} not found`);
        const body = new FormData();
        for (const [key, value] of Object.entries(fields)) body.append(`_1_${key}`, value);
        body.append("0", JSON.stringify(state ? [{ error: null }, "$K1"] : ["$K1"]));
        const cookies = (await context.cookies()).map((c) => `${c.name}=${c.value}`).join("; ");
        const response = await fetch(`${appUrl}${route}`, { method: "POST", body, headers: { "next-action": id, origin: appUrl, cookie: cookies, accept: "text/x-component" } });
        return { status: response.status, body: await response.text() };
      };

      await page.goto("/sign-in");
      await page.fill("#email", users[role].email);
      await page.fill("#password", password);
      await page.locator('form button[type="submit"]').first().click();
      await page.waitForURL("**/app");

      // Navigation and routes.
      const visible = nav.filter((item) => !item.permission || can(item.permission)).map((item) => item.href);
      await check("navigation", async () => {
        const links = new Set(await page.locator("nav a, aside a").evaluateAll((nodes) => nodes.map((n) => n.getAttribute("href"))));
        for (const item of nav) assert.equal(links.has(item.href), visible.includes(item.href), `nav ${item.href}`);
      });
      for (const href of visible) {
        await check(`route ${href}`, async () => {
          const text = await open(href);
          assert.ok(!text.includes(DENIED_PAGE), "unexpected denial");
          assert.ok(!/Application error|This page couldn.t load|tidak dapat dimuatkan/i.test(text), "page failed to load");
        });
      }
      for (const [href, permission] of [
        ["/app/journals", "journal.read"], ["/app/journals/new", "journal.draft"], ["/app/customers", "ar.customer.read"],
        [`/app/customers/${customer}`, "ar.customer.read"], ["/app/opening-balances", "opening_balance.post"], ["/app/settings/myinvois", "einvoice.read"],
      ]) {
        if (!can(permission)) await check(`denied route ${href}`, async () => assert.ok((await open(href)).includes(DENIED_PAGE), "denial message missing"));
      }

      // Buttons and forms.
      const controls = [
        ["/app/customers", "ar.customer.read", () => expectField("code", can("ar.customer.create"))],
        ["/app/sales/invoices/new", null, () => expectField("customerId", can("ar.invoice.create"))],
        [`/app/sales/invoices/${draftInvoice}`, "ar.invoice.create", async () => {
          await expectButton("Pos invois", can("ar.invoice.post"));
          await expectButton("Batal invois", can("ar.invoice.cancel"));
        }],
        [`/app/journals/${draftJournal}`, "journal.read", async () => {
          await expectButton("Pos jurnal", can("journal.post"));
          await expectButton("Batal draf", can("journal.draft"));
        }],
        [`/app/journals/${postedJournal}`, "journal.read", () => expectButton("Songsang jurnal", can("journal.reverse"))],
        ["/app/expenses", null, async () => {
          await expectField("payee", can("ops.expense.create"));
          await expectButton("Pos", can("ops.expense.post"));
        }],
        ["/app/transfers", null, () => expectField("fromAccountId", can("ops.transfer.post"))],
        ["/app/inventory/products", null, () => expectButton("Cipta", can("inventory.manage"))],
        ["/app/suppliers", null, () => expectButton("Cipta", can("ap.supplier.create"))],
        ["/app/settings/accounts", null, () => expectField("accountTypeCode", can("account.manage"))],
        ["/app/settings/mappings", null, () => expectField("receivable", can("settings.manage"))],
        ["/app/import", null, async () => assert.equal((await page.locator("#importKindSecond").count()) > 0, can("ar.customer.create"), "import confirmation")],
        ["/app/settings/branches", null, () => expectField("code", can("branch.manage"))],
        ["/app/settings/fiscal-years", null, async () => {
          assert.ok((await page.locator("main").innerText()).includes(current.starts_on), "fiscal periods not listed");
          await expectButton("Cipta tahun kewangan", can("period.lock"));
          await expectButton("Kunci", can("period.lock"));
          await expectButton("Tutup", can("period.close"));
        }],
        ["/app/settings/myinvois", "einvoice.read", async () => {
          const text = await page.locator("main").innerText();
          assert.ok(text.includes("seeded failure"), "submission error not shown");
          await expectButton("Simpan profil syarikat", can("settings.manage"));
          await expectButton("Simpan kelayakan", can("settings.manage"));
          await expectButton("Simpan jenis cukai", can("settings.manage"));
          await expectButton("Proses giliran sekarang", can("ar.myinvois.submit"));
          await expectButton("Cuba semula", can("ar.myinvois.submit"));
          await expectButton("Tolak dokumen", can("einvoice.cancel"));
        }],
      ];
      for (const [href, required, verify] of controls) {
        if (required && !can(required)) continue;
        await check(`controls ${href}`, async () => {
          await open(href);
          await verify();
        });
      }
      if (role === "auditor" || role === "viewer") {
        for (const href of ["/app/sales/invoices", "/app/sales/credit-notes", "/app/receipts", "/app/purchases/bills", "/app/assets", "/app/equity", "/app/inventory/stock", "/app/sales/cash", "/app/daily-close", "/app/reconciliation", "/app/settings/members"]) {
          await check(`no write controls ${href}`, async () => {
            await open(href);
            const forms = await page.locator('main form button[type="submit"]').allInnerTexts();
            assert.deepEqual(forms, [], "write controls shown");
          });
        }
      }

      // Reports.
      for (const href of ["/app/reports/profit-loss", "/app/reports/balance-sheet", "/app/reports/trial-balance", "/app/reports/ledger"]) {
        await check(`report ${href}`, async () => {
          await open(href);
          assert.ok((await page.locator("main table tbody tr").count()) > 0, "report has no rows");
        });
      }
      await check("report profit and loss amount", async () => assert.ok((await open("/app/reports/profit-loss")).includes(revenue)));
      await check("trial balance API", async () => assert.equal((await api("GET", `/api/accounting/trial-balance?companyId=${company}&asOf=${today}`)).status, 200));

      // Forbidden operations through server actions, the app API, and the database API.
      const before = await snapshot();
      const db = users[role].db;
      const forbidden = [
        ["ar.invoice.post", { action: ["postInvoiceAction", { id: draftInvoice }, false], api: [`/api/ar/sales-invoices/${draftInvoice}/post`, {}], rpc: ["post_sales_invoice", { p_invoice_id: draftInvoice, p_credit_override: false, p_override_reason: null }] }],
        ["ar.invoice.cancel", { action: ["cancelInvoiceAction", { id: draftInvoice }, false], api: [`/api/ar/sales-invoices/${draftInvoice}/cancel`, {}], rpc: ["cancel_sales_invoice", { p_invoice_id: draftInvoice }] }],
        ["journal.post", { action: ["postJournalAction", { id: draftJournal }], api: [`/api/accounting/journals/${draftJournal}/post`, {}], rpc: ["post_journal", { p_journal_id: draftJournal }] }],
        ["journal.reverse", { action: ["reverseJournalAction", { id: postedJournal, reversalDate: today, reason: "x" }], api: [`/api/accounting/journals/${postedJournal}/reverse`, { reversalDate: today, reason: "x" }], rpc: ["reverse_journal", { p_journal_id: postedJournal, p_reversal_date: today, p_reason: "x" }] }],
        ["period.lock", { action: ["lockPeriodAction", { id: other.id }, false], api: [`/api/accounting/periods/${other.id}/lock`, {}], rpc: ["lock_fiscal_period", { p_period_id: other.id }] }],
        ["period.close", { action: ["closePeriodAction", { id: other.id }, false], api: [`/api/accounting/periods/${other.id}/close`, {}], rpc: ["close_fiscal_period", { p_period_id: other.id }] }],
        ["period.lock", { action: ["createFiscalYearAction", { startYear: String(year + 1) }], rpc: ["create_fiscal_year", { p_company_id: company, p_start_year: year + 1 }] }],
        ["ops.expense.post", { action: ["postExpenseAction", { id: expense }], rpc: ["post_expense", { p_expense_id: expense }] }],
        ["ops.transfer.post", { action: ["createTransferAction", { date: today, fromAccountId: accounts["1000"], toAccountId: accounts["1100"], amount: "1" }] }],
        ["ar.myinvois.submit", { action: ["retryMyInvoisAction", { id: submission }], api: ["/api/ar/myinvois/action", { submissionId: submission, action: "retry" }], rpc: ["request_myinvois_action", { p_submission_id: submission, p_action: "retry" }] }],
        ["ar.myinvois.submit", { action: ["submitMyInvoisAction", { myinvoisSource: `sales_invoice:${postedInvoice}` }], api: ["/api/ar/myinvois/submit", { companyId: company, sourceType: "sales_invoice", sourceId: postedInvoice, environment: "sandbox" }], rpc: ["queue_myinvois_submission", { p_company_id: company, p_source_type: "sales_invoice", p_source_id: postedInvoice, p_environment: "sandbox" }] }],
        ["einvoice.cancel", { action: ["rejectMyInvoisAction", { rejectUuid: "RECEIVEDUUID0001", rejectReason: "x" }], api: ["/api/ar/myinvois/reject", { companyId: company, uuid: "RECEIVEDUUID0001", reason: "x" }], rpc: ["request_myinvois_rejection", { p_company_id: company, p_environment: "sandbox", p_uuid: "RECEIVEDUUID0001", p_reason: "x" }] }],
        ["settings.manage", { action: ["saveMyInvoisCredentialsAction", { clientId: "a", clientSecret: "b", certificate: "c", privateKey: "d" }], rpc: ["update_myinvois_company_profile", { p_company_id: company, p_profile: {} }] }],
        ["branch.manage", { action: ["createBranchAction", { code: "XX", name: "Forbidden" }] }],
        ["ar.customer.create", { action: ["createCustomerAction", { code: "NOPE", name: "Forbidden" }], api: ["/api/ar/customers", { companyId: company, code: "NOPE", name: "Forbidden", customerType: "business" }] }],
        ["ops.expense.create", { action: ["createExpenseAction", { date: today, payee: "x", description: "x", amount: "1", expenseAccountId: accounts["6000"] }] }],
        ["journal.draft", { api: ["/api/accounting/journals", { companyId: company, journalDate: today, description: "x", lines: [{ accountId: accounts["6000"], debit: "1", credit: "0" }, { accountId: accounts["1000"], debit: "0", credit: "1" }] }] }],
      ];
      let denied = 0;
      for (const [permission, probes] of forbidden) {
        if (can(permission)) continue;
        if (probes.action) {
          const [name, fields, state = true] = probes.action;
          await check(`server action ${name}`, async () => {
            const result = await action(name, fields, { state });
            if (state) {
              assert.ok(result.body.includes(DENIED_ACTION) || result.body.includes(DENIED_PAGE) || result.body.includes("You do not have permission"), `no denial message (${result.status}): ${result.body.slice(0, 200)}`);
            } else {
              assert.ok(result.status >= 400 || result.body.includes(":E{"), `action was not rejected (${result.status})`);
            }
            denied += 1;
          });
        }
        if (probes.api) {
          await check(`api ${probes.api[0]}`, async () => {
            const result = await api("POST", ...probes.api);
            assert.ok(result.status === 403 || result.status === 400, `unexpected ${result.status}: ${result.body.slice(0, 200)}`);
            assert.ok(!/Invalid .* payload/.test(result.body), "probe payload was invalid");
            denied += 1;
          });
        }
        if (probes.rpc) {
          await check(`rpc ${probes.rpc[0]}`, async () => {
            const { error } = await db.rpc(...probes.rpc);
            assert.ok(error && /permission denied/.test(error.message), `unexpected result: ${error?.message ?? "success"}`);
            denied += 1;
          });
        }
      }
      await check("worker functions are private", async () => {
        for (const [name, args] of [["claim_myinvois_jobs", { p_environment: "sandbox" }], ["load_myinvois_credentials", { p_company_id: company, p_environment: "sandbox" }]]) {
          const { error } = await db.rpc(name, args);
          assert.ok(error, `${name} was callable`);
        }
        const credentials = await db.from("integration_credentials").select("id");
        assert.ok(credentials.error || credentials.data.length === 0, "credentials readable");
      });
      if (!can("member.manage")) {
        await check("cannot promote self", async () => {
          await db.from("memberships").update({ role_code: "owner" }).eq("user_id", users[role].id);
          await db.from("sales_invoices").update({ status: "posted" }).eq("id", draftInvoice);
          await db.from("fiscal_periods").update({ status: "closed" }).eq("id", other.id);
        });
      }
      await check("data unchanged after forbidden attempts", async () => assert.equal(await snapshot(), before));

      // Allowed writes through the UI.
      if (can("ar.customer.create")) {
        await check("create customer in UI", async () => {
          await open("/app/customers");
          await page.fill("#code", `C-${role}`);
          await page.fill("#name", `Customer by ${role}`);
          await button("Cipta").click();
          await page.getByText("Disimpan.").waitFor();
          await page.getByText(`Customer by ${role}`).waitFor();
        });
      }
      if (can("journal.post")) {
        await check("post journal in UI", async () => {
          const id = await journal(today, `E2E ${role}`);
          await open(`/app/journals/${id}`);
          await button("Pos jurnal").click();
          await button("Songsang jurnal").waitFor();
        });
      }
      if (can("period.lock")) {
        await check("lock and unlock period in UI", async () => {
          await open("/app/settings/fiscal-years");
          const row = page.locator("main tr", { hasText: other.starts_on }).filter({ has: page.getByRole("button") });
          await row.getByRole("button", { name: "Kunci", exact: true }).click();
          await row.getByRole("button", { name: "Buka kunci", exact: true }).waitFor();
          await open(`/app/journals/${lockedJournal}`);
          await button("Pos jurnal").click();
          await page.getByText("Tempoh perakaunan untuk tarikh ini telah dikunci atau ditutup.").waitFor();
          await open("/app/settings/fiscal-years");
          await row.getByRole("button", { name: "Buka kunci", exact: true }).click();
          await row.getByRole("button", { name: "Kunci", exact: true }).waitFor();
        });
      }
      if (role === "owner") {
        await check("MyInvois tax type in UI", async () => {
          await open("/app/settings/myinvois");
          await page.selectOption("#taxCodeId", { index: 1 });
          await page.selectOption("#taxType", "02");
          await button("Simpan jenis cukai").click();
          await page.locator("main td", { hasText: "02 Cukai perkhidmatan" }).waitFor();
        });
        await check("MyInvois rejects invalid certificate", async () => {
          await page.fill("#clientId", "id");
          await page.fill("#clientSecret", "not-a-real-secret");
          await page.fill("#certificate", "invalid");
          await page.fill("#privateKey", "invalid");
          await button("Simpan kelayakan").click();
          await page.getByText("MyInvois signing certificate is not a valid PEM certificate").waitFor();
        });
        await check("MyInvois retry stops without usable credentials", async () => {
          await button("Cuba semula").click();
          await page.getByText("Stored MyInvois credentials could not be decrypted").waitFor();
          assert.equal((await rows(admin.from("myinvois_exchanges").select("id").eq("company_id", company))).length, 0);
          await rows(admin.from("ar_myinvois_submissions").update({ last_error: "seeded failure" }).eq("id", submission));
        });
      }
      if (role === "accountant") {
        await check("MyInvois status and cancel controls in UI", async () => {
          const id = await invoice();
          await rpc(owner, "post_sales_invoice", { p_invoice_id: id, p_credit_override: false, p_override_reason: null });
          revenue = "RM 200.00";
          await open("/app/settings/myinvois");
          await page.selectOption("#myinvoisSource", `sales_invoice:${id}`);
          await button("Hantar ke MyInvois (sandbox)").click();
          await page.locator("main tr", { hasText: "Stored MyInvois credentials could not be decrypted" }).waitFor();
          const [row] = await rows(admin.from("ar_myinvois_submissions").select("id").eq("source_id", id));
          await rpc(owner, "request_myinvois_action", { p_submission_id: row.id, p_action: "retry" });
          const [claimed] = await rpc(admin, "claim_myinvois_jobs", { p_environment: "sandbox", p_limit: 1, p_company_id: company });
          await rpc(admin, "finish_myinvois_job", { p_submission_id: row.id, p_lease: claimed.lease_token, p_result: {
            status: "valid", submission_uid: "E2ESUBMISSION01", uuid: "E2EDOCUMENT0001", long_id: "E2ELONG", validated_at: new Date().toISOString() } });
          await open("/app/settings/myinvois");
          assert.equal(await page.getByRole("link", { name: "E2EDOCUMENT0001" }).getAttribute("href"), "https://preprod.myinvois.hasil.gov.my/E2EDOCUMENT0001/share/E2ELONG");
          await button("Semak status").click();
          const validRow = page.locator("main tr", { hasText: "E2EDOCUMENT0001" });
          await validRow.getByText("Stored MyInvois credentials could not be decrypted").waitFor();
          await page.selectOption("#cancelSubmission", row.id);
          await page.fill("#cancelReason", "E2E cancel");
          await button("Batal di MyInvois").click();
          await page.locator("section", { has: page.locator("#myinvois-cancel") }).getByText("Disimpan.").waitFor();
          await page.fill("#rejectUuid", "E2ERECEIVED0001");
          await page.fill("#rejectReason", "E2E reject");
          await button("Tolak dokumen").click();
          await page.locator("main td", { hasText: "E2ERECEIVED0001" }).waitFor();
          const audits = await rows(admin.from("audit_events").select("action").eq("company_id", company).like("action", "myinvois.%"));
          for (const name of ["myinvois.queued", "myinvois.refresh_requested", "myinvois.cancel_requested", "myinvois.rejection_requested", "myinvois.rejection_failed"]) {
            assert.ok(audits.some((a) => a.action === name), `missing audit ${name}`);
          }
        });
      }
      await check("no browser errors", async () => assert.deepEqual(pageErrors, []));
      report.push(`${role}: ${checks} checks, ${visible.length} navigation routes, ${denied} forbidden operations rejected`);
      console.log(report.at(-1));
      await context.close();
    }

    const cron = await fetch(`${appUrl}/api/cron/myinvois`, { method: "POST" });
    assert.equal(cron.status, 401);
    const allowed = await fetch(`${appUrl}/api/cron/myinvois`, { method: "POST", headers: { authorization: `Bearer ${cronSecret}` } });
    assert.equal(allowed.status, 200);
    const anonymous = await fetch(`${appUrl}/api/ar/myinvois/submit`, { method: "POST", body: "{}" });
    assert.equal(anonymous.status, 401);
  } finally {
    await browser.close();
  }
  if (failures.length > 0) throw new Error(`${failures.length} role checks failed:\n${failures.join("\n")}`);
  console.log("All role browser tests passed.");
}
