-- Statement, role, and closed-period assertions for migrations 023-027.
-- All users and records exist only in the disposable test database.

INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
  ('c4000000-0000-0000-0000-000000000001', 'owner-ops@example.test', '{"full_name":"Owner Ops"}'),
  ('c4000000-0000-0000-0000-000000000002', 'bookkeeper-ops@example.test', '{"full_name":"Bookkeeper Ops"}'),
  ('c4000000-0000-0000-0000-000000000003', 'auditor-ops@example.test', '{"full_name":"Auditor Ops"}'),
  ('c4000000-0000-0000-0000-000000000004', 'viewer-ops@example.test', '{"full_name":"Viewer Ops"}'),
  ('c4000000-0000-0000-0000-000000000005', 'outsider-ops@example.test', '{"full_name":"Outsider Ops"}');

GRANT authenticated TO postgres;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'c4000000-0000-0000-0000-000000000001', false);
SELECT public.create_company('Ops Statements A', NULL, NULL, 'HQ Ops A');
SELECT set_config('request.jwt.claim.sub', 'c4000000-0000-0000-0000-000000000005', false);
SELECT public.create_company('Ops Statements B', NULL, NULL, 'HQ Ops B');
RESET ROLE;

CREATE TEMP TABLE ops_t (key text PRIMARY KEY, id uuid NOT NULL);
INSERT INTO ops_t SELECT 'company', id FROM public.companies WHERE legal_name = 'Ops Statements A';
INSERT INTO ops_t SELECT 'other', id FROM public.companies WHERE legal_name = 'Ops Statements B';

INSERT INTO public.memberships (company_id, user_id, role_code, status)
SELECT id, 'c4000000-0000-0000-0000-000000000002'::uuid, 'bookkeeper', 'active' FROM ops_t WHERE key = 'company'
UNION ALL
SELECT id, 'c4000000-0000-0000-0000-000000000003'::uuid, 'auditor', 'active' FROM ops_t WHERE key = 'company'
UNION ALL
SELECT id, 'c4000000-0000-0000-0000-000000000004'::uuid, 'viewer', 'active' FROM ops_t WHERE key = 'company';

CREATE FUNCTION pg_temp.ops_id(p_key text) RETURNS uuid
LANGUAGE sql STABLE AS $$ SELECT id FROM ops_t WHERE key = p_key $$;

CREATE FUNCTION pg_temp.ops_expect_error(p_sql text, p_fragment text) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  BEGIN
    EXECUTE p_sql;
  EXCEPTION WHEN others THEN
    IF position(p_fragment IN SQLERRM) = 0 THEN
      RAISE EXCEPTION 'expected error containing "%" from %, got "%"', p_fragment, p_sql, SQLERRM;
    END IF;
    RETURN;
  END;
  RAISE EXCEPTION 'expected error containing "%" from %', p_fragment, p_sql;
END;
$$;

CREATE FUNCTION pg_temp.ops_journal(p_date date, p_label text, p_debit text, p_credit text, p_amount numeric)
RETURNS uuid LANGUAGE plpgsql AS $$
DECLARE
  v_company uuid := pg_temp.ops_id('company');
  v_id uuid;
BEGIN
  INSERT INTO public.journal_entries (company_id, journal_date, description, created_by)
  VALUES (v_company, p_date, p_label, auth.uid()) RETURNING id INTO v_id;
  INSERT INTO public.journal_lines (company_id, journal_id, line_number, account_id, debit, credit)
  SELECT v_company, v_id, 1, id, p_amount, 0 FROM public.chart_of_accounts WHERE company_id = v_company AND code = p_debit;
  INSERT INTO public.journal_lines (company_id, journal_id, line_number, account_id, debit, credit)
  SELECT v_company, v_id, 2, id, 0, p_amount FROM public.chart_of_accounts WHERE company_id = v_company AND code = p_credit;
  RETURN v_id;
END;
$$;

CREATE FUNCTION pg_temp.ops_pl(p_code text, p_from date, p_to date) RETURNS numeric
LANGUAGE sql STABLE AS $$
  SELECT amount FROM public.profit_and_loss(pg_temp.ops_id('company'), p_from, p_to) WHERE account_code = p_code
$$;

CREATE FUNCTION pg_temp.ops_bs(p_code text, p_as_of date) RETURNS numeric
LANGUAGE sql STABLE AS $$
  SELECT amount FROM public.balance_sheet(pg_temp.ops_id('company'), p_as_of) WHERE account_code = p_code
$$;

CREATE FUNCTION pg_temp.ops_eq(p_actual numeric, p_expected numeric, p_label text) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  IF p_actual IS DISTINCT FROM p_expected THEN
    RAISE EXCEPTION '% expected %, got %', p_label, p_expected, p_actual;
  END IF;
END;
$$;

GRANT SELECT, INSERT ON ops_t TO authenticated;
GRANT EXECUTE ON FUNCTION pg_temp.ops_id(text) TO authenticated;
GRANT EXECUTE ON FUNCTION pg_temp.ops_expect_error(text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION pg_temp.ops_journal(date, text, text, text, numeric) TO authenticated;
GRANT EXECUTE ON FUNCTION pg_temp.ops_pl(text, date, date) TO authenticated;
GRANT EXECUTE ON FUNCTION pg_temp.ops_bs(text, date) TO authenticated;
GRANT EXECUTE ON FUNCTION pg_temp.ops_eq(numeric, numeric, text) TO authenticated;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'c4000000-0000-0000-0000-000000000001', false);
SELECT public.create_fiscal_year(pg_temp.ops_id('company'), 2026);
SELECT public.ensure_default_chart(pg_temp.ops_id('company'));

-- Posted activity in May.
SELECT public.post_journal(pg_temp.ops_journal('2026-05-05', 'ops posted sale', '1000', '4000', 100));
SELECT public.post_journal(pg_temp.ops_journal('2026-05-06', 'ops posted expense', '6000', '1000', 30));

-- Reversed original stays in May; its reversal lands in June.
INSERT INTO ops_t VALUES ('reversed', pg_temp.ops_journal('2026-05-10', 'ops reversed sale', '1000', '4000', 50));
SELECT public.post_journal(pg_temp.ops_id('reversed'));
SELECT public.reverse_journal(pg_temp.ops_id('reversed'), '2026-06-02', 'statement test reversal');

-- Out-of-range posted activity.
SELECT public.post_journal(pg_temp.ops_journal('2026-04-15', 'ops april sale', '1000', '4000', 7));
SELECT public.post_journal(pg_temp.ops_journal('2026-07-01', 'ops july sale', '1000', '4000', 11));

-- Draft and cancelled journals must be ignored.
INSERT INTO ops_t VALUES ('draft', pg_temp.ops_journal('2026-05-12', 'ops draft sale', '1000', '4000', 1000));
SELECT public.cancel_draft_journal(pg_temp.ops_journal('2026-05-13', 'ops cancelled expense', '6000', '1000', 500));

SELECT pg_temp.ops_eq(pg_temp.ops_pl('4000', '2026-05-01', '2026-05-31'), 150, 'May revenue');
SELECT pg_temp.ops_eq(pg_temp.ops_pl('6000', '2026-05-01', '2026-05-31'), 30, 'May expense');
SELECT pg_temp.ops_eq(pg_temp.ops_pl('5000', '2026-05-01', '2026-05-31'), 0, 'unused P&L account');
SELECT pg_temp.ops_eq(pg_temp.ops_pl('4000', '2026-06-01', '2026-06-30'), -50, 'June reversal');
SELECT pg_temp.ops_eq(pg_temp.ops_pl('4000', '2026-05-01', '2026-06-30'), 100, 'May-June revenue net');
SELECT pg_temp.ops_eq(pg_temp.ops_bs('1000', '2026-05-31'), 127, 'cash at May end');
SELECT pg_temp.ops_eq(pg_temp.ops_bs('1000', '2026-06-30'), 77, 'cash at June end');
SELECT pg_temp.ops_eq(pg_temp.ops_bs('3000', '2026-06-30'), 0, 'unused balance sheet account');

DO $$
DECLARE
  v_rows integer;
BEGIN
  SELECT count(*) INTO v_rows FROM public.profit_and_loss(pg_temp.ops_id('company'), '2026-05-01', '2026-05-31');
  IF v_rows <> 5 THEN RAISE EXCEPTION 'profit_and_loss expected 5 accounts, got %', v_rows; END IF;
  SELECT count(*) INTO v_rows FROM public.balance_sheet(pg_temp.ops_id('company'), '2026-05-31');
  IF v_rows <> 15 THEN RAISE EXCEPTION 'balance_sheet expected 15 accounts, got %', v_rows; END IF;
END;
$$;

-- Invoice cancellation and credit-note correction.
INSERT INTO ops_t VALUES ('customer', public.create_customer(
  pg_temp.ops_id('company'), 'OPS1', 'Ops customer', 'business', 'local', NULL, 'MYR',
  NULL, NULL, NULL, NULL, NULL, NULL, NULL
));
INSERT INTO ops_t VALUES ('invoice_cancel', public.create_sales_invoice(
  pg_temp.ops_id('company'), pg_temp.ops_id('customer'), '2026-08-01', '2026-08-31', 'MYR', 1, 'exclusive', 0,
  '[{"description":"Cancel me","quantity":"1","unit_price":"20"}]'::jsonb
));
INSERT INTO ops_t VALUES ('invoice', public.create_sales_invoice(
  pg_temp.ops_id('company'), pg_temp.ops_id('customer'), '2026-08-02', '2026-09-01', 'MYR', 1, 'exclusive', 0,
  '[{"description":"Credit me","quantity":"1","unit_price":"40"}]'::jsonb
));
SELECT public.cancel_sales_invoice(pg_temp.ops_id('invoice_cancel'));
SELECT public.post_sales_invoice(pg_temp.ops_id('invoice'));
SELECT pg_temp.ops_expect_error(
  format('SELECT public.cancel_sales_invoice(%L)', pg_temp.ops_id('invoice')),
  'use a credit note'
);
SELECT public.post_credit_note(public.create_credit_note(
  pg_temp.ops_id('invoice'), '2026-08-03',
  '[{"description":"Full credit","quantity":"1","amount":"40","tax_amount":"0"}]'::jsonb
));

DO $$
BEGIN
  IF (SELECT status FROM public.sales_invoices WHERE id = pg_temp.ops_id('invoice_cancel')) <> 'cancelled' THEN
    RAISE EXCEPTION 'draft invoice was not cancelled';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.sales_invoice_events
    WHERE invoice_id = pg_temp.ops_id('invoice_cancel') AND event_type = 'cancelled' AND created_by = auth.uid()
  ) THEN
    RAISE EXCEPTION 'invoice cancellation left no event trail';
  END IF;
  IF (SELECT status FROM public.sales_invoices WHERE id = pg_temp.ops_id('invoice')) <> 'credited' THEN
    RAISE EXCEPTION 'fully credited invoice was not marked credited';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.sales_invoice_events
    WHERE invoice_id = pg_temp.ops_id('invoice') AND event_type = 'credited'
  ) THEN
    RAISE EXCEPTION 'credit note left no invoice event trail';
  END IF;
END;
$$;
SELECT pg_temp.ops_eq(pg_temp.ops_pl('4000', '2026-08-01', '2026-08-31'), 0, 'August revenue after credit note');
SELECT pg_temp.ops_eq(pg_temp.ops_bs('1200', '2026-08-31'), 0, 'receivable after credit note');

-- Operations records used by the role checks.
INSERT INTO ops_t VALUES ('product', public.create_product(pg_temp.ops_id('company'), 'OPS-SKU', 'Ops item', 'goods', 10, 5, true));
SELECT public.post_stock_movement(pg_temp.ops_id('company'), pg_temp.ops_id('product'), '2026-09-01', 'receipt', 4, 5);
INSERT INTO ops_t VALUES ('expense', public.create_expense(
  pg_temp.ops_id('company'), '2026-09-02', 'Ops payee', 'Ops expense', 8, 'cash',
  (SELECT id FROM public.chart_of_accounts WHERE company_id = pg_temp.ops_id('company') AND code = '6000')
));
SELECT public.post_expense(pg_temp.ops_id('expense'));
INSERT INTO ops_t VALUES ('expense_draft', public.create_expense(
  pg_temp.ops_id('company'), '2026-09-03', 'Ops payee', 'Ops draft expense', 3, 'cash',
  (SELECT id FROM public.chart_of_accounts WHERE company_id = pg_temp.ops_id('company') AND code = '6000')
));
INSERT INTO ops_t SELECT 'expense_account', id FROM public.chart_of_accounts
WHERE company_id = pg_temp.ops_id('company') AND code = '6000';
INSERT INTO ops_t SELECT 'period1', id FROM public.fiscal_periods
WHERE company_id = pg_temp.ops_id('company') AND period_number = 1;

-- Bookkeeper: drafts and selected operations, no journal posting or period control.
SELECT set_config('request.jwt.claim.sub', 'c4000000-0000-0000-0000-000000000002', false);
INSERT INTO ops_t VALUES ('bk_draft', pg_temp.ops_journal('2026-09-04', 'ops bookkeeper draft', '6000', '1000', 2));
SELECT pg_temp.ops_expect_error(format('SELECT public.post_journal(%L)', pg_temp.ops_id('bk_draft')), 'permission denied: journal.post');
SELECT pg_temp.ops_expect_error(format('SELECT public.post_expense(%L)', pg_temp.ops_id('expense_draft')), 'permission denied: ops.expense.post');
SELECT pg_temp.ops_expect_error(format('SELECT public.close_fiscal_period(%L)', pg_temp.ops_id('period1')), 'permission denied: period.close');
SELECT pg_temp.ops_expect_error(format('SELECT public.cancel_sales_invoice(%L)', pg_temp.ops_id('invoice')), 'permission denied: ar.invoice.cancel');
SELECT pg_temp.ops_expect_error(
  format('SELECT public.create_cash_transfer(%L, %L, %L, %L, 1, %L)', pg_temp.ops_id('company'), '2026-09-04',
    pg_temp.ops_id('expense_account'), pg_temp.ops_id('expense_account'), 'nope'),
  'permission denied: ops.transfer.post'
);
SELECT public.create_expense(pg_temp.ops_id('company'), '2026-09-04', 'BK', 'Bookkeeper draft', 1, 'cash', pg_temp.ops_id('expense_account'));
SELECT public.cancel_draft_journal(pg_temp.ops_id('bk_draft'));

-- Auditor: read-only with audit history.
SELECT set_config('request.jwt.claim.sub', 'c4000000-0000-0000-0000-000000000003', false);
DO $$
BEGIN
  IF (SELECT count(*) FROM public.journal_entries WHERE company_id = pg_temp.ops_id('company')) = 0 THEN
    RAISE EXCEPTION 'auditor could not read journals';
  END IF;
  IF (SELECT count(*) FROM public.audit_events WHERE company_id = pg_temp.ops_id('company')) = 0 THEN
    RAISE EXCEPTION 'auditor could not read audit events';
  END IF;
  IF (SELECT count(*) FROM public.expenses WHERE company_id = pg_temp.ops_id('company')) = 0 THEN
    RAISE EXCEPTION 'auditor could not read expenses';
  END IF;
END;
$$;
SELECT pg_temp.ops_eq(pg_temp.ops_pl('4000', '2026-05-01', '2026-05-31'), 150, 'auditor revenue');
SELECT pg_temp.ops_expect_error(format('SELECT public.post_journal(%L)', pg_temp.ops_id('draft')), 'permission denied: journal.post');
SELECT pg_temp.ops_expect_error(
  format('SELECT public.create_expense(%L, %L, %L, %L, 1, %L, %L)', pg_temp.ops_id('company'), '2026-09-05', 'A', 'A', 'cash', pg_temp.ops_id('expense_account')),
  'permission denied: ops.expense.create'
);
SELECT pg_temp.ops_expect_error(
  format('SELECT public.post_stock_movement(%L, %L, %L, %L, 1, 1)', pg_temp.ops_id('company'), pg_temp.ops_id('product'), '2026-09-05', 'receipt'),
  'permission denied: inventory.manage'
);

-- Viewer: statements through report.read, no writes.
SELECT set_config('request.jwt.claim.sub', 'c4000000-0000-0000-0000-000000000004', false);
SELECT pg_temp.ops_eq(pg_temp.ops_pl('4000', '2026-05-01', '2026-05-31'), 150, 'viewer revenue');
SELECT pg_temp.ops_eq(pg_temp.ops_bs('1000', '2026-05-31'), 127, 'viewer cash');
SELECT pg_temp.ops_eq(
  (SELECT sum(credit - debit) FROM public.general_ledger(pg_temp.ops_id('company'), NULL, '2026-05-01', '2026-05-31') WHERE account_code = '4000'),
  150, 'viewer general ledger revenue'
);
SELECT pg_temp.ops_expect_error(
  format('SELECT public.create_cash_sale(%L, %L, %L, %L, 1)', pg_temp.ops_id('company'), '2026-09-05', 'cash', 'nope'),
  'permission denied: ops.cash_sale.post'
);
SELECT pg_temp.ops_expect_error(
  format('SELECT public.create_fixed_asset(%L, %L, %L, %L, 10, 0, 12)', pg_temp.ops_id('company'), 'V1', 'nope', '2026-09-05'),
  'permission denied: ops.asset.manage'
);
SELECT pg_temp.ops_expect_error(
  format('SELECT public.create_equity_event(%L, %L, %L, 1, %L, %L)', pg_temp.ops_id('company'), '2026-09-05', 'capital', 'bank', 'nope'),
  'permission denied: ops.equity.post'
);
SELECT pg_temp.ops_expect_error(
  format('INSERT INTO public.journal_entries (company_id, journal_date) VALUES (%L, %L)', pg_temp.ops_id('company'), '2026-09-05'),
  'row-level security'
);

-- Outsider cannot read statements.
SELECT set_config('request.jwt.claim.sub', 'c4000000-0000-0000-0000-000000000005', false);
SELECT pg_temp.ops_expect_error(
  format('SELECT * FROM public.profit_and_loss(%L, %L, %L)', pg_temp.ops_id('company'), '2026-05-01', '2026-05-31'),
  'permission denied: report.read'
);
SELECT pg_temp.ops_expect_error(
  format('SELECT * FROM public.balance_sheet(%L, %L)', pg_temp.ops_id('company'), '2026-05-31'),
  'permission denied: report.read'
);

-- Posted operations rows cannot be edited by clients.
SELECT set_config('request.jwt.claim.sub', 'c4000000-0000-0000-0000-000000000001', false);
DO $$
BEGIN
  BEGIN
    UPDATE public.expenses SET amount = 999 WHERE id = pg_temp.ops_id('expense');
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  IF (SELECT amount FROM public.expenses WHERE id = pg_temp.ops_id('expense')) <> 8 THEN
    RAISE EXCEPTION 'posted expense was edited by a client';
  END IF;
END;
$$;

-- Closed period rejects manual and operations posting.
SELECT public.close_fiscal_period(pg_temp.ops_id('period1'));
INSERT INTO ops_t VALUES ('closed_draft', pg_temp.ops_journal('2026-04-20', 'ops closed period draft', '6000', '1000', 4));
SELECT pg_temp.ops_expect_error(format('SELECT public.post_journal(%L)', pg_temp.ops_id('closed_draft')), 'locked or closed period');
INSERT INTO ops_t VALUES ('closed_expense', public.create_expense(
  pg_temp.ops_id('company'), '2026-04-21', 'Closed', 'Closed period expense', 4, 'cash', pg_temp.ops_id('expense_account')
));
SELECT pg_temp.ops_expect_error(format('SELECT public.post_expense(%L)', pg_temp.ops_id('closed_expense')), 'locked or closed period');
SELECT pg_temp.ops_expect_error(
  format('SELECT public.post_stock_movement(%L, %L, %L, %L, 1, 5)', pg_temp.ops_id('company'), pg_temp.ops_id('product'), '2026-04-22', 'receipt'),
  'locked or closed period'
);
DO $$
BEGIN
  IF (SELECT status FROM public.expenses WHERE id = pg_temp.ops_id('closed_expense')) <> 'draft' THEN
    RAISE EXCEPTION 'closed-period expense changed status';
  END IF;
  IF (SELECT quantity_on_hand FROM public.products WHERE id = pg_temp.ops_id('product')) <> 4 THEN
    RAISE EXCEPTION 'closed-period stock movement changed stock';
  END IF;
END;
$$;
SELECT public.cancel_draft_journal(pg_temp.ops_id('closed_draft'));
SELECT public.reopen_fiscal_period(pg_temp.ops_id('period1'));
SELECT public.post_expense(pg_temp.ops_id('closed_expense'));

RESET ROLE;

DO $$
BEGIN
  IF has_function_privilege('anon', 'public.profit_and_loss(uuid, date, date)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.balance_sheet(uuid, date)', 'EXECUTE') THEN
    RAISE EXCEPTION 'anon can execute statement functions';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.memberships
    WHERE company_id = pg_temp.ops_id('company')
      AND user_id = 'c4000000-0000-0000-0000-000000000001'
      AND role_code = 'owner' AND status = 'active'
  ) THEN
    RAISE EXCEPTION 'owner membership changed during role checks';
  END IF;
END;
$$;
