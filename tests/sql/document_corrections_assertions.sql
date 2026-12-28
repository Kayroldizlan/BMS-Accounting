-- Cancellation and reversal assertions for migration 028.
-- All users and records exist only in the disposable test database.

INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
  ('d5000000-0000-0000-0000-000000000001', 'owner-fix@example.test', '{"full_name":"Owner Fix"}'),
  ('d5000000-0000-0000-0000-000000000002', 'bookkeeper-fix@example.test', '{"full_name":"Bookkeeper Fix"}'),
  ('d5000000-0000-0000-0000-000000000003', 'auditor-fix@example.test', '{"full_name":"Auditor Fix"}'),
  ('d5000000-0000-0000-0000-000000000004', 'viewer-fix@example.test', '{"full_name":"Viewer Fix"}'),
  ('d5000000-0000-0000-0000-000000000005', 'outsider-fix@example.test', '{"full_name":"Outsider Fix"}');

GRANT authenticated TO postgres;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'd5000000-0000-0000-0000-000000000001', false);
SELECT public.create_company('Corrections A', NULL, NULL, 'HQ Fix A');
SELECT set_config('request.jwt.claim.sub', 'd5000000-0000-0000-0000-000000000005', false);
SELECT public.create_company('Corrections B', NULL, NULL, 'HQ Fix B');
RESET ROLE;

CREATE TEMP TABLE fx (key text PRIMARY KEY, id uuid NOT NULL);
INSERT INTO fx SELECT 'company', id FROM public.companies WHERE legal_name = 'Corrections A';
INSERT INTO public.memberships (company_id, user_id, role_code, status)
SELECT id, 'd5000000-0000-0000-0000-000000000002'::uuid, 'bookkeeper', 'active' FROM fx WHERE key = 'company'
UNION ALL SELECT id, 'd5000000-0000-0000-0000-000000000003'::uuid, 'auditor', 'active' FROM fx WHERE key = 'company'
UNION ALL SELECT id, 'd5000000-0000-0000-0000-000000000004'::uuid, 'viewer', 'active' FROM fx WHERE key = 'company';

CREATE FUNCTION pg_temp.fx(p_key text) RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT id FROM fx WHERE key = p_key $$;
CREATE FUNCTION pg_temp.fx_acct(p_code text) RETURNS uuid LANGUAGE sql STABLE AS $$
  SELECT id FROM public.chart_of_accounts WHERE company_id = pg_temp.fx('company') AND code = p_code $$;
CREATE FUNCTION pg_temp.fx_err(p_sql text, p_fragment text) RETURNS void LANGUAGE plpgsql AS $$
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
CREATE FUNCTION pg_temp.fx_eq(p_actual numeric, p_expected numeric, p_label text) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
  IF p_actual IS DISTINCT FROM p_expected THEN RAISE EXCEPTION '% expected %, got %', p_label, p_expected, p_actual; END IF;
END;
$$;
CREATE FUNCTION pg_temp.fx_bal(p_code text) RETURNS numeric LANGUAGE sql STABLE AS $$
  SELECT COALESCE(sum(debit - credit), 0) FROM public.general_ledger(pg_temp.fx('company'), pg_temp.fx_acct(p_code)) $$;
CREATE FUNCTION pg_temp.fx_fix(p_type text, p_key text, p_action text, p_date date DEFAULT '2026-06-15') RETURNS uuid
LANGUAGE sql AS $$ SELECT public.correct_document(p_type, pg_temp.fx(p_key), p_action, p_date, 'test correction') $$;
CREATE FUNCTION pg_temp.fx_fix_err(p_type text, p_key text, p_action text, p_fragment text, p_date date DEFAULT '2026-06-15') RETURNS void
LANGUAGE sql AS $$
  SELECT pg_temp.fx_err(format('SELECT pg_temp.fx_fix(%L, %L, %L, %L)', p_type, p_key, p_action, p_date), p_fragment) $$;
CREATE FUNCTION pg_temp.fx_check(p_type text, p_key text, p_action text) RETURNS void LANGUAGE plpgsql AS $$
DECLARE
  c public.document_corrections%ROWTYPE;
BEGIN
  SELECT * INTO c FROM public.document_corrections WHERE document_type = p_type AND document_id = pg_temp.fx(p_key);
  IF NOT FOUND OR c.action <> p_action OR c.reason <> 'test correction' OR c.created_by IS NULL THEN
    RAISE EXCEPTION 'missing correction record for % %', p_type, p_key;
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM public.audit_events WHERE company_id = c.company_id AND entity_id = c.document_id::text
      AND action = p_type || CASE WHEN p_action = 'cancel' THEN '.cancelled' ELSE '.reversed' END
  ) THEN
    RAISE EXCEPTION 'missing audit event for % %', p_type, p_key;
  END IF;
  IF c.original_journal_id IS NOT NULL THEN
    IF (SELECT status FROM public.journal_entries WHERE id = c.original_journal_id) <> 'reversed'
       OR (SELECT reversal_of_id FROM public.journal_entries WHERE id = c.reversal_journal_id) <> c.original_journal_id
       OR (SELECT journal_date FROM public.journal_entries WHERE id = c.reversal_journal_id) <> c.effective_date THEN
      RAISE EXCEPTION 'reversal journal mismatch for % %', p_type, p_key;
    END IF;
  END IF;
END;
$$;

GRANT SELECT, INSERT ON fx TO authenticated;
DO $$
DECLARE f regprocedure;
BEGIN
  FOR f IN SELECT oid::regprocedure FROM pg_proc WHERE pronamespace = pg_my_temp_schema() LOOP
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated', f);
  END LOOP;
END;
$$;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'd5000000-0000-0000-0000-000000000001', false);
SELECT public.create_fiscal_year(pg_temp.fx('company'), 2026);
SELECT public.ensure_default_chart(pg_temp.fx('company'));

-- Credit note.
INSERT INTO fx VALUES ('customer', public.create_customer(pg_temp.fx('company'), 'FX1', 'Fix customer', 'business', 'local', NULL, 'MYR',
  NULL, NULL, NULL, NULL, NULL, NULL, NULL));
INSERT INTO fx VALUES ('invoice', public.create_sales_invoice(pg_temp.fx('company'), pg_temp.fx('customer'), '2026-05-01', '2026-05-31',
  'MYR', 1, 'exclusive', 0, '[{"description":"Service","quantity":"1","unit_price":"100"}]'::jsonb));
SELECT public.post_sales_invoice(pg_temp.fx('invoice'));
INSERT INTO fx VALUES ('inv_cancel', public.create_sales_invoice(pg_temp.fx('company'), pg_temp.fx('customer'), '2026-05-01', '2026-05-31',
  'MYR', 1, 'exclusive', 0, '[{"description":"Drop","quantity":"1","unit_price":"5"}]'::jsonb));
SELECT public.cancel_sales_invoice(pg_temp.fx('inv_cancel'));
SELECT pg_temp.fx_eq((SELECT count(*) FROM public.audit_events WHERE action = 'invoice.cancelled' AND entity_id = pg_temp.fx('inv_cancel')::text), 1, 'invoice cancel audit');

INSERT INTO fx VALUES ('cn_draft', public.create_credit_note(pg_temp.fx('invoice'), '2026-05-02', '[{"description":"x","quantity":"1","amount":"10"}]'::jsonb));
SELECT pg_temp.fx_fix('sales_credit_note', 'cn_draft', 'cancel');
SELECT pg_temp.fx_check('sales_credit_note', 'cn_draft', 'cancel');
SELECT pg_temp.fx_fix_err('sales_credit_note', 'cn_draft', 'cancel', 'already corrected');
SELECT pg_temp.fx_err(format('SELECT public.post_credit_note(%L)', pg_temp.fx('cn_draft')), 'already posted');

INSERT INTO fx VALUES ('cn_tax', public.create_credit_note(pg_temp.fx('invoice'), '2026-05-02', '[{"description":"x","quantity":"1","amount":"10","tax_amount":"1"}]'::jsonb));
SELECT pg_temp.fx_err(format('SELECT public.post_credit_note(%L)', pg_temp.fx('cn_tax')), 'tax exceeds the invoice tax');

INSERT INTO fx VALUES ('cn', public.create_credit_note(pg_temp.fx('invoice'), '2026-05-03', '[{"description":"all","quantity":"1","amount":"100"}]'::jsonb));
SELECT public.post_credit_note(pg_temp.fx('cn'));
SELECT pg_temp.fx_fix_err('sales_credit_note', 'cn', 'cancel', 'only a draft document');
SELECT pg_temp.fx_fix_err('sales_credit_note', 'cn', 'reverse', 'before the original', '2026-05-02');
SELECT pg_temp.fx_err(format('SELECT public.correct_document(%L, %L, %L, %L, %L)', 'sales_credit_note', pg_temp.fx('cn'), 'reverse', '2026-06-15', '  '), 'reason is required');
SELECT pg_temp.fx_err(format('SELECT public.reverse_journal(%L, %L, %L)', (SELECT journal_id FROM public.sales_credit_notes WHERE id = pg_temp.fx('cn')), '2026-06-15', 'x'), 'source document');
SELECT pg_temp.fx_fix('sales_credit_note', 'cn', 'reverse');
SELECT pg_temp.fx_check('sales_credit_note', 'cn', 'reverse');
SELECT pg_temp.fx_fix_err('sales_credit_note', 'cn', 'reverse', 'already corrected');
DO $$
BEGIN
  IF (SELECT status FROM public.sales_invoices WHERE id = pg_temp.fx('invoice')) <> 'posted'
     OR (SELECT outstanding_amount FROM public.sales_invoices WHERE id = pg_temp.fx('invoice')) <> 100 THEN
    RAISE EXCEPTION 'invoice was not restored after credit note reversal';
  END IF;
END;
$$;
SELECT pg_temp.fx_eq(pg_temp.fx_bal('1200'), 100, 'receivable after credit reversal');
SELECT pg_temp.fx_eq(public.customer_statement_opening(pg_temp.fx('company'), pg_temp.fx('customer'), '2026-06-01'), 0, 'statement opening before reversal');
SELECT pg_temp.fx_eq(public.customer_statement_opening(pg_temp.fx('company'), pg_temp.fx('customer'), '2026-07-01'), 100, 'statement opening after reversal');
SELECT pg_temp.fx_eq((SELECT balance FROM public.customer_statement(pg_temp.fx('company'), pg_temp.fx('customer'), '2026-05-01', '2026-06-30')
  WHERE document_type = 'credit_note_reversal'), 100, 'statement reversal line');

INSERT INTO fx VALUES ('cn_mi', public.create_credit_note(pg_temp.fx('invoice'), '2026-05-04', '[{"description":"mi","quantity":"1","amount":"10"}]'::jsonb));
SELECT public.post_credit_note(pg_temp.fx('cn_mi'));
SELECT public.queue_myinvois_submission(pg_temp.fx('company'), 'sales_credit_note', pg_temp.fx('cn_mi'), 'sandbox');
SELECT pg_temp.fx_fix_err('sales_credit_note', 'cn_mi', 'reverse', 'MyInvois');

-- Stock.
INSERT INTO fx VALUES ('product', public.create_product(pg_temp.fx('company'), 'FX-SKU', 'Fix item', 'goods', 20, 5, true));
INSERT INTO fx VALUES ('stock_in', public.post_stock_movement(pg_temp.fx('company'), pg_temp.fx('product'), '2026-05-05', 'receipt', 10, 5));
INSERT INTO fx VALUES ('stock_out', public.post_stock_movement(pg_temp.fx('company'), pg_temp.fx('product'), '2026-05-06', 'issue', 4, 5));
SELECT pg_temp.fx_fix_err('stock_movement', 'stock_in', 'reverse', 'stock cannot go negative');
SELECT pg_temp.fx_fix('stock_movement', 'stock_out', 'reverse');
SELECT pg_temp.fx_check('stock_movement', 'stock_out', 'reverse');
SELECT pg_temp.fx_eq((SELECT quantity_on_hand FROM public.products WHERE id = pg_temp.fx('product')), 10, 'stock after issue reversal');
SELECT pg_temp.fx_eq(pg_temp.fx_bal('1300'), 50, 'inventory after issue reversal');
SELECT pg_temp.fx_eq(pg_temp.fx_bal('5000'), 0, 'cogs after issue reversal');
INSERT INTO fx VALUES ('stock_zero', public.post_stock_movement(pg_temp.fx('company'), pg_temp.fx('product'), '2026-05-07', 'adjustment', 1, 0));
SELECT pg_temp.fx_fix('stock_movement', 'stock_zero', 'reverse');
SELECT pg_temp.fx_check('stock_movement', 'stock_zero', 'reverse');
SELECT pg_temp.fx_eq((SELECT quantity_on_hand FROM public.products WHERE id = pg_temp.fx('product')), 10, 'stock after zero-cost reversal');

-- Cash sale with stock.
SELECT pg_temp.fx_err(format('SELECT public.record_cash_sale(%L, %L, %L, %L, 20, %L, NULL)', pg_temp.fx('company'), '2026-05-08', 'cash', 'bad', pg_temp.fx('product')), 'stock quantity is required');
SELECT pg_temp.fx_err(format('SELECT public.record_cash_sale(%L, %L, %L, %L, 20, %L, 99)', pg_temp.fx('company'), '2026-05-08', 'cash', 'too many', pg_temp.fx('product')), 'stock cannot go negative');
SELECT pg_temp.fx_eq((SELECT count(*) FROM public.cash_sales WHERE company_id = pg_temp.fx('company')), 0, 'no orphan cash sale');
INSERT INTO fx VALUES ('sale', public.record_cash_sale(pg_temp.fx('company'), '2026-05-08', 'cash', 'Sale', 40, pg_temp.fx('product'), 2));
INSERT INTO fx SELECT 'sale_move', id FROM public.stock_movements WHERE reference = pg_temp.fx('sale')::text;
SELECT pg_temp.fx_fix_err('stock_movement', 'sale_move', 'reverse', 'reverse the cash sale');
SELECT pg_temp.fx_fix('cash_sale', 'sale', 'reverse');
SELECT pg_temp.fx_check('cash_sale', 'sale', 'reverse');
SELECT pg_temp.fx_check('stock_movement', 'sale_move', 'reverse');
SELECT pg_temp.fx_eq((SELECT count(*) FROM public.document_corrections WHERE document_id = pg_temp.fx('sale_move') AND parent_correction_id IS NOT NULL), 1, 'linked stock correction');
SELECT pg_temp.fx_eq((SELECT quantity_on_hand FROM public.products WHERE id = pg_temp.fx('product')), 10, 'stock after sale reversal');
SELECT pg_temp.fx_eq(pg_temp.fx_bal('5000'), 0, 'cogs after sale reversal');
INSERT INTO fx VALUES ('sale_draft', public.create_cash_sale(pg_temp.fx('company'), '2026-05-08', 'cash', 'Draft', 5));
SELECT pg_temp.fx_fix('cash_sale', 'sale_draft', 'cancel');
SELECT pg_temp.fx_check('cash_sale', 'sale_draft', 'cancel');

-- Asset and depreciation.
INSERT INTO fx VALUES ('asset', public.record_fixed_asset(pg_temp.fx('company'), 'FX-A', 'Laptop', '2026-05-01', 120, 20, 12, 'bank'));
SELECT public.post_asset_depreciation(pg_temp.fx('asset'), '2026-05-31', 10);
SELECT public.post_asset_depreciation(pg_temp.fx('asset'), '2026-06-01', 5);
SELECT pg_temp.fx_err(format('SELECT public.post_asset_depreciation(%L, %L, 90)', pg_temp.fx('asset'), '2026-06-02'), 'depreciable amount');
INSERT INTO fx SELECT 'dep1', id FROM public.asset_depreciations WHERE asset_id = pg_temp.fx('asset') AND amount = 10;
INSERT INTO fx SELECT 'dep2', id FROM public.asset_depreciations WHERE asset_id = pg_temp.fx('asset') AND amount = 5;
SELECT pg_temp.fx_fix_err('fixed_asset', 'asset', 'reverse', 'depreciation first');
SELECT pg_temp.fx_fix('asset_depreciation', 'dep1', 'reverse');
SELECT pg_temp.fx_check('asset_depreciation', 'dep1', 'reverse');
SELECT pg_temp.fx_eq((SELECT accumulated_depreciation FROM public.fixed_assets WHERE id = pg_temp.fx('asset')), 5, 'accumulated depreciation');
SELECT pg_temp.fx_eq(pg_temp.fx_bal('1510'), -5, 'accumulated depreciation account');
SELECT pg_temp.fx_fix('asset_depreciation', 'dep2', 'reverse');
SELECT pg_temp.fx_fix('fixed_asset', 'asset', 'reverse');
SELECT pg_temp.fx_check('fixed_asset', 'asset', 'reverse');
SELECT pg_temp.fx_eq(pg_temp.fx_bal('1500'), 0, 'asset account');
SELECT pg_temp.fx_eq(pg_temp.fx_bal('1510'), 0, 'accumulated depreciation cleared');
INSERT INTO fx VALUES ('asset_draft', public.create_fixed_asset(pg_temp.fx('company'), 'FX-B', 'Draft', '2026-05-01', 10, 0, 12));
SELECT pg_temp.fx_fix('fixed_asset', 'asset_draft', 'cancel');
SELECT pg_temp.fx_check('fixed_asset', 'asset_draft', 'cancel');

-- Equity, transfer, expense.
INSERT INTO fx VALUES ('equity', public.record_equity_event(pg_temp.fx('company'), '2026-05-10', 'capital', 500, 'bank', 'Capital'));
INSERT INTO fx VALUES ('transfer', public.record_cash_transfer(pg_temp.fx('company'), '2026-05-11', pg_temp.fx_acct('1100'), pg_temp.fx_acct('1000'), 50, 'Move'));
INSERT INTO fx VALUES ('expense', public.record_expense(pg_temp.fx('company'), '2026-05-12', 'Shop', 'Paper', 12, 'cash', pg_temp.fx_acct('6000')));
INSERT INTO fx VALUES ('voucher', public.record_expense(pg_temp.fx('company'), '2026-05-12', 'Shop', 'Ink', 3, 'bank', pg_temp.fx_acct('6000'), 'voucher'));
SELECT pg_temp.fx_fix('equity_event', 'equity', 'reverse');
SELECT pg_temp.fx_fix('cash_transfer', 'transfer', 'reverse');
SELECT pg_temp.fx_fix('expense', 'expense', 'reverse');
SELECT pg_temp.fx_fix('expense', 'voucher', 'reverse');
SELECT pg_temp.fx_check('equity_event', 'equity', 'reverse');
SELECT pg_temp.fx_check('cash_transfer', 'transfer', 'reverse');
SELECT pg_temp.fx_check('expense', 'expense', 'reverse');
SELECT pg_temp.fx_check('expense', 'voucher', 'reverse');
SELECT pg_temp.fx_eq(pg_temp.fx_bal('3000'), 0, 'capital cleared');
SELECT pg_temp.fx_eq(pg_temp.fx_bal('1100'), 0, 'bank cleared');
SELECT pg_temp.fx_eq(pg_temp.fx_bal('6000'), 0, 'expense cleared');
SELECT pg_temp.fx_eq(pg_temp.fx_bal('1000'), -50, 'cash holds only the stock receipt');
INSERT INTO fx VALUES ('eq_draft', public.create_equity_event(pg_temp.fx('company'), '2026-05-10', 'capital', 1, 'bank', 'd'));
INSERT INTO fx VALUES ('tr_draft', public.create_cash_transfer(pg_temp.fx('company'), '2026-05-10', pg_temp.fx_acct('1100'), pg_temp.fx_acct('1000'), 1, 'd'));
SELECT pg_temp.fx_fix('equity_event', 'eq_draft', 'cancel');
SELECT pg_temp.fx_fix('cash_transfer', 'tr_draft', 'cancel');

-- Bank-reconciled documents stay put.
INSERT INTO fx VALUES ('recon', public.record_expense(pg_temp.fx('company'), '2026-05-13', 'Bank', 'Fee', 2, 'bank', pg_temp.fx_acct('6000')));
INSERT INTO fx VALUES ('stmt', public.add_bank_statement_line(pg_temp.fx('company'), pg_temp.fx_acct('1100'), '2026-05-13', 'Fee', -2));
SELECT public.match_bank_statement_line(pg_temp.fx('stmt'), (
  SELECT jl.id FROM public.journal_lines jl JOIN public.expenses e ON e.journal_id = jl.journal_id
  WHERE e.id = pg_temp.fx('recon') AND jl.account_id = pg_temp.fx_acct('1100')));
SELECT pg_temp.fx_fix_err('expense', 'recon', 'reverse', 'bank-reconciled');
SELECT public.unmatch_bank_statement_line(pg_temp.fx('stmt'));
SELECT pg_temp.fx_fix('expense', 'recon', 'reverse');
SELECT pg_temp.fx_check('expense', 'recon', 'reverse');
SELECT pg_temp.fx_eq(pg_temp.fx_bal('1100'), 0, 'bank cleared after unmatch');

INSERT INTO fx VALUES ('receipt', public.create_customer_receipt(pg_temp.fx('company'), pg_temp.fx('customer'), '2026-05-14', 'bank', 3));
SELECT public.post_customer_receipt(pg_temp.fx('receipt'));
INSERT INTO fx VALUES ('stmt_receipt', public.add_bank_statement_line(pg_temp.fx('company'), pg_temp.fx_acct('1100'), '2026-05-14', 'Receipt', 3));
SELECT public.match_bank_statement_line(pg_temp.fx('stmt_receipt'), (
  SELECT jl.id FROM public.journal_lines jl JOIN public.customer_receipts r ON r.journal_id = jl.journal_id
  WHERE r.id = pg_temp.fx('receipt') AND jl.account_id = pg_temp.fx_acct('1100')));
SELECT pg_temp.fx_err(format('SELECT public.cancel_customer_receipt(%L, %L)', pg_temp.fx('receipt'), 'x'), 'bank-reconciled');
SELECT public.unmatch_bank_statement_line(pg_temp.fx('stmt_receipt'));
SELECT public.cancel_customer_receipt(pg_temp.fx('receipt'), 'test correction');
SELECT pg_temp.fx_eq(pg_temp.fx_bal('1100'), 0, 'bank cleared after receipt cancellation');

-- Daily closing.
INSERT INTO fx VALUES ('close', public.post_daily_closing(pg_temp.fx('company'), '2026-06-20', 0, 'count'));
SELECT pg_temp.fx_fix('daily_closing', 'close', 'reverse', '2026-06-20');
SELECT pg_temp.fx_check('daily_closing', 'close', 'reverse');
SELECT pg_temp.fx_eq(pg_temp.fx_bal('1000'), -50, 'cash after closing reversal');
INSERT INTO fx VALUES ('close2', public.post_daily_closing(pg_temp.fx('company'), '2026-06-20', 0, 'recount'));
SELECT pg_temp.fx_eq((SELECT count(*) FROM public.daily_closings WHERE company_id = pg_temp.fx('company') AND status = 'posted'), 1, 'new closing on same date');
SELECT pg_temp.fx_fix('daily_closing', 'close2', 'reverse', '2026-06-20');

-- Locked period.
INSERT INTO fx VALUES ('locked', public.record_expense(pg_temp.fx('company'), '2026-07-01', 'Shop', 'Locked', 4, 'cash', pg_temp.fx_acct('6000')));
INSERT INTO fx SELECT 'july', id FROM public.fiscal_periods WHERE company_id = pg_temp.fx('company') AND period_number = 4;
SELECT public.lock_fiscal_period(pg_temp.fx('july'));
SELECT pg_temp.fx_fix_err('expense', 'locked', 'reverse', 'locked or closed period', '2026-07-10');
SELECT pg_temp.fx_fix_err('stock_movement', 'stock_in', 'reverse', 'locked or closed period', '2026-07-10');
SELECT pg_temp.fx_err(format('SELECT public.post_stock_movement(%L, %L, %L, %L, 1, 0)', pg_temp.fx('company'), pg_temp.fx('product'), '2026-07-10', 'adjustment'), 'locked or closed period');
SELECT pg_temp.fx_eq((SELECT count(*) FROM public.document_corrections WHERE document_id IN (pg_temp.fx('locked'), pg_temp.fx('stock_in'))), 0, 'no partial correction');
SELECT public.unlock_fiscal_period(pg_temp.fx('july'));

SELECT pg_temp.fx_err(format('INSERT INTO public.journal_entries (company_id, journal_date, source_type, reversal_of_id) VALUES (%L, %L, %L, %L)',
  pg_temp.fx('company'), '2026-07-02', 'manual', (SELECT journal_id FROM public.expenses WHERE id = pg_temp.fx('locked'))), 'row-level security');

-- Roles.
INSERT INTO fx VALUES ('ex_draft', public.create_expense(pg_temp.fx('company'), '2026-07-02', 'Shop', 'Draft', 1, 'cash', pg_temp.fx_acct('6000')));
SELECT set_config('request.jwt.claim.sub', 'd5000000-0000-0000-0000-000000000002', false);
SELECT pg_temp.fx_fix_err('expense', 'locked', 'reverse', 'permission denied: ops.reverse', '2026-07-10');
SELECT pg_temp.fx_fix_err('sales_credit_note', 'cn_mi', 'reverse', 'permission denied: ar.credit_note.reverse');
SELECT pg_temp.fx_fix('expense', 'ex_draft', 'cancel');
SELECT pg_temp.fx_err(format('SELECT public.record_expense(%L, %L, %L, %L, 1, %L, %L)', pg_temp.fx('company'), '2026-07-02', 'a', 'b', 'cash', pg_temp.fx_acct('6000')), 'permission denied: ops.expense.post');

SELECT set_config('request.jwt.claim.sub', 'd5000000-0000-0000-0000-000000000003', false);
SELECT pg_temp.fx_check('expense', 'ex_draft', 'cancel');
SELECT pg_temp.fx_fix_err('expense', 'locked', 'reverse', 'permission denied: ops.reverse', '2026-07-10');
SELECT pg_temp.fx_eq((SELECT count(*) FROM public.ar_settings WHERE company_id = pg_temp.fx('company')), 1, 'auditor reads ar settings');
SELECT pg_temp.fx_err(format('UPDATE public.document_corrections SET reason = %L', 'x'), 'permission denied');

SELECT set_config('request.jwt.claim.sub', 'd5000000-0000-0000-0000-000000000004', false);
SELECT pg_temp.fx_eq((SELECT count(*) FROM public.fiscal_periods WHERE company_id = pg_temp.fx('company')), 12, 'viewer reads periods');
SELECT pg_temp.fx_eq((SELECT count(*) FROM public.customers WHERE company_id = pg_temp.fx('company')), 1, 'viewer reads customers');
SELECT pg_temp.fx_fix_err('expense', 'locked', 'cancel', 'permission denied: ops.expense.create');

SELECT set_config('request.jwt.claim.sub', 'd5000000-0000-0000-0000-000000000005', false);
SELECT pg_temp.fx_fix_err('expense', 'locked', 'reverse', 'permission denied', '2026-07-10');
SELECT pg_temp.fx_eq((SELECT count(*) FROM public.document_corrections WHERE company_id = pg_temp.fx('company')), 0, 'outsider sees no corrections');

-- Immutability even for the table owner.
RESET ROLE;
SELECT pg_temp.fx_err(format('UPDATE public.expenses SET amount = 1 WHERE id = %L', pg_temp.fx('locked')), 'immutable');
SELECT pg_temp.fx_err(format('UPDATE public.expenses SET status = %L WHERE id = %L', 'reversed', pg_temp.fx('locked')), 'correction record');
SELECT pg_temp.fx_err(format('DELETE FROM public.expenses WHERE id = %L', pg_temp.fx('locked')), 'cannot be deleted');
SELECT pg_temp.fx_err(format('UPDATE public.expenses SET status = %L WHERE id = %L', 'posted', pg_temp.fx('expense')), 'immutable');
SELECT pg_temp.fx_err(format('UPDATE public.sales_credit_notes SET total = 1 WHERE id = %L', pg_temp.fx('cn_mi')), 'immutable');
SELECT pg_temp.fx_err(format('UPDATE public.sales_credit_note_lines SET amount = 1 WHERE credit_note_id = %L', pg_temp.fx('cn_mi')), 'immutable');
SELECT pg_temp.fx_err(format('UPDATE public.stock_movements SET quantity = 1 WHERE id = %L', pg_temp.fx('stock_in')), 'immutable');
SELECT pg_temp.fx_err(format('DELETE FROM public.document_corrections WHERE document_id = %L', pg_temp.fx('cn')), 'immutable');

DO $$
BEGIN
  IF has_function_privilege('anon', 'public.correct_document(text, uuid, text, date, text)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.post_credit_note(uuid)', 'EXECUTE')
     OR NOT has_function_privilege('authenticated', 'public.post_credit_note(uuid)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.reverse_document_journal(uuid, uuid, uuid, text, date, text)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.record_document_correction(uuid, text, uuid, text, date, text, uuid, uuid, uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'correction function grants are too broad';
  END IF;
END;
$$;
