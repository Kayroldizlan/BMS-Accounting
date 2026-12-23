-- Phase 1 accounting assertions. Users exist only in the disposable test database.

INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
  ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'owner-p1@example.test', '{"full_name":"Owner P1"}'),
  ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'owner-p1b@example.test', '{"full_name":"Owner P1B"}'),
  ('cccccccc-cccc-cccc-cccc-cccccccccccc', 'bookkeeper-p1@example.test', '{"full_name":"Bookkeeper P1"}');

GRANT authenticated TO postgres;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', false);
SELECT public.create_company('Phase One A', NULL, NULL, 'HQ A');
SELECT set_config('request.jwt.claim.sub', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', false);
SELECT public.create_company('Phase One B', NULL, NULL, 'HQ B');
RESET ROLE;

INSERT INTO public.memberships (company_id, user_id, role_code, status)
SELECT id, 'cccccccc-cccc-cccc-cccc-cccccccccccc', 'bookkeeper', 'active'
FROM public.companies WHERE legal_name = 'Phase One A';

CREATE TEMP TABLE p1 AS
SELECT
  (SELECT id FROM public.companies WHERE legal_name = 'Phase One A') AS company_a,
  (SELECT id FROM public.companies WHERE legal_name = 'Phase One B') AS company_b;

GRANT SELECT ON p1 TO authenticated;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', false);

SELECT public.create_fiscal_year((SELECT company_a FROM p1), 2026);

INSERT INTO public.chart_of_accounts (company_id, code, name, account_type_code, normal_balance, is_postable)
VALUES
  ((SELECT company_a FROM p1), '1000', 'Cash', 'bank', 'debit', true),
  ((SELECT company_a FROM p1), '3000', 'Capital', 'equity', 'credit', true),
  ((SELECT company_a FROM p1), '4000', 'Sales', 'operating_revenue', 'credit', true),
  ((SELECT company_a FROM p1), '5000', 'Rent', 'operating_expense', 'debit', true),
  ((SELECT company_a FROM p1), '1999', 'Inactive cash', 'bank', 'debit', true);

UPDATE public.chart_of_accounts
SET is_active = false
WHERE company_id = (SELECT company_a FROM p1) AND code = '1999';

SELECT set_config('request.jwt.claim.sub', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', false);
INSERT INTO public.chart_of_accounts (company_id, code, name, account_type_code, normal_balance)
VALUES ((SELECT company_b FROM p1), '1000', 'Cash B', 'bank', 'debit');
RESET ROLE;
ALTER TABLE p1 ADD COLUMN cash_b uuid;
UPDATE p1 SET cash_b = (
  SELECT id FROM public.chart_of_accounts WHERE company_id = company_b AND code = '1000'
);
GRANT SELECT ON p1 TO authenticated;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', false);

-- Balanced draft, then post.
INSERT INTO public.journal_entries (company_id, journal_date, description, created_by)
VALUES ((SELECT company_a FROM p1), '2026-04-10', 'Capital introduced', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');

INSERT INTO public.journal_lines (company_id, journal_id, line_number, account_id, debit, credit)
SELECT (SELECT company_a FROM p1), je.id, 1, cash.id, 1000.0000, 0
FROM public.journal_entries je
JOIN public.chart_of_accounts cash ON cash.company_id = je.company_id AND cash.code = '1000'
WHERE je.description = 'Capital introduced';

INSERT INTO public.journal_lines (company_id, journal_id, line_number, account_id, debit, credit)
SELECT (SELECT company_a FROM p1), je.id, 2, capital.id, 0, 1000.0000
FROM public.journal_entries je
JOIN public.chart_of_accounts capital ON capital.company_id = je.company_id AND capital.code = '3000'
WHERE je.description = 'Capital introduced';

SELECT public.post_journal(id) FROM public.journal_entries WHERE description = 'Capital introduced';

DO $$
DECLARE
  v_status text;
  v_number text;
  v_audit integer;
BEGIN
  SELECT status, journal_number INTO v_status, v_number
  FROM public.journal_entries WHERE description = 'Capital introduced';
  IF v_status <> 'posted' OR v_number <> 'JV-000001' THEN
    RAISE EXCEPTION 'balanced journal was not posted with a company sequence, got % %', v_status, v_number;
  END IF;
  SELECT count(*) INTO v_audit FROM public.audit_events WHERE action = 'journal.posted';
  IF v_audit < 1 THEN
    RAISE EXCEPTION 'posting did not write an audit event';
  END IF;
END;
$$;

-- Duplicate posting.
DO $$
BEGIN
  BEGIN
    PERFORM public.post_journal(id) FROM public.journal_entries WHERE description = 'Capital introduced';
    RAISE EXCEPTION 'duplicate posting should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'duplicate posting should have failed' THEN RAISE; END IF;
  END;
END;
$$;

-- Posted journal immutability. RLS hides the posted row from client updates;
-- the trigger rejects any update or delete that reaches the table.
UPDATE public.journal_entries SET description = 'changed' WHERE description = 'Capital introduced';
DELETE FROM public.journal_entries WHERE description = 'Capital introduced';

DO $$
DECLARE
  v_description text;
BEGIN
  SELECT description INTO v_description
  FROM public.journal_entries
  WHERE journal_number = 'JV-000001';
  IF v_description <> 'Capital introduced' THEN
    RAISE EXCEPTION 'posted journal was modified by a client update';
  END IF;
END;
$$;

RESET ROLE;
DO $$
BEGIN
  BEGIN
    UPDATE public.journal_entries SET description = 'changed' WHERE journal_number = 'JV-000001';
    RAISE EXCEPTION 'posted journal update should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'posted journal update should have failed' THEN RAISE; END IF;
  END;
  BEGIN
    DELETE FROM public.journal_entries WHERE journal_number = 'JV-000001';
    RAISE EXCEPTION 'posted journal delete should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'posted journal delete should have failed' THEN RAISE; END IF;
  END;
END;
$$;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', false);

-- Draft editing is allowed.
INSERT INTO public.journal_entries (company_id, journal_date, description, created_by)
VALUES ((SELECT company_a FROM p1), '2026-04-11', 'Draft sale', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');
UPDATE public.journal_entries SET description = 'Draft sale edited' WHERE description = 'Draft sale';

-- Unbalanced journal.
INSERT INTO public.journal_entries (company_id, journal_date, description, created_by)
VALUES ((SELECT company_a FROM p1), '2026-04-12', 'Unbalanced', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');
INSERT INTO public.journal_lines (company_id, journal_id, line_number, account_id, debit, credit)
SELECT (SELECT company_a FROM p1), je.id, 1, a.id, 50, 0
FROM public.journal_entries je
JOIN public.chart_of_accounts a ON a.company_id = je.company_id AND a.code = '1000'
WHERE je.description = 'Unbalanced';
INSERT INTO public.journal_lines (company_id, journal_id, line_number, account_id, debit, credit)
SELECT (SELECT company_a FROM p1), je.id, 2, a.id, 0, 40
FROM public.journal_entries je
JOIN public.chart_of_accounts a ON a.company_id = je.company_id AND a.code = '4000'
WHERE je.description = 'Unbalanced';

DO $$
BEGIN
  BEGIN
    PERFORM public.post_journal(id) FROM public.journal_entries WHERE description = 'Unbalanced';
    RAISE EXCEPTION 'unbalanced journal should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'unbalanced journal should have failed' THEN RAISE; END IF;
  END;
END;
$$;

-- Inactive account.
INSERT INTO public.journal_entries (company_id, journal_date, description, created_by)
VALUES ((SELECT company_a FROM p1), '2026-04-12', 'Inactive account', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');
INSERT INTO public.journal_lines (company_id, journal_id, line_number, account_id, debit, credit)
SELECT (SELECT company_a FROM p1), je.id, 1, a.id, 10, 0
FROM public.journal_entries je
JOIN public.chart_of_accounts a ON a.company_id = je.company_id AND a.code = '1999'
WHERE je.description = 'Inactive account';
INSERT INTO public.journal_lines (company_id, journal_id, line_number, account_id, debit, credit)
SELECT (SELECT company_a FROM p1), je.id, 2, a.id, 0, 10
FROM public.journal_entries je
JOIN public.chart_of_accounts a ON a.company_id = je.company_id AND a.code = '4000'
WHERE je.description = 'Inactive account';

DO $$
BEGIN
  BEGIN
    PERFORM public.post_journal(id) FROM public.journal_entries WHERE description = 'Inactive account';
    RAISE EXCEPTION 'inactive account should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'inactive account should have failed' THEN RAISE; END IF;
  END;
END;
$$;

-- Cross-company account is rejected by the line guard.
DO $$
BEGIN
  BEGIN
    INSERT INTO public.journal_lines (company_id, journal_id, line_number, account_id, debit, credit)
    SELECT (SELECT company_a FROM p1), je.id, 1, (SELECT cash_b FROM p1), 5, 0
    FROM public.journal_entries je
    WHERE je.description = 'Draft sale edited';
    RAISE EXCEPTION 'cross-company account should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'cross-company account should have failed' THEN RAISE; END IF;
  END;
END;
$$;

-- Bookkeeper cannot post.
SELECT set_config('request.jwt.claim.sub', 'cccccccc-cccc-cccc-cccc-cccccccccccc', false);
DO $$
BEGIN
  BEGIN
    PERFORM public.post_journal(id) FROM public.journal_entries WHERE description = 'Draft sale edited';
    RAISE EXCEPTION 'bookkeeper posting should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'bookkeeper posting should have failed' THEN RAISE; END IF;
  END;
END;
$$;
SELECT set_config('request.jwt.claim.sub', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', false);

-- Locked period.
SELECT public.lock_fiscal_period(id)
FROM public.fiscal_periods
WHERE company_id = (SELECT company_a FROM p1) AND period_number = 1;

INSERT INTO public.journal_entries (company_id, journal_date, description, created_by)
VALUES ((SELECT company_a FROM p1), '2026-04-20', 'Locked period', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');
INSERT INTO public.journal_lines (company_id, journal_id, line_number, account_id, debit, credit)
SELECT (SELECT company_a FROM p1), je.id, 1, a.id, 25, 0
FROM public.journal_entries je
JOIN public.chart_of_accounts a ON a.company_id = je.company_id AND a.code = '5000'
WHERE je.description = 'Locked period';
INSERT INTO public.journal_lines (company_id, journal_id, line_number, account_id, debit, credit)
SELECT (SELECT company_a FROM p1), je.id, 2, a.id, 0, 25
FROM public.journal_entries je
JOIN public.chart_of_accounts a ON a.company_id = je.company_id AND a.code = '1000'
WHERE je.description = 'Locked period';

DO $$
BEGIN
  BEGIN
    PERFORM public.post_journal(id) FROM public.journal_entries WHERE description = 'Locked period';
    RAISE EXCEPTION 'locked period posting should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'locked period posting should have failed' THEN RAISE; END IF;
  END;
END;
$$;

SELECT public.unlock_fiscal_period(id)
FROM public.fiscal_periods
WHERE company_id = (SELECT company_a FROM p1) AND period_number = 1;

-- Cancel leftover drafts so period close can proceed later.
SELECT public.cancel_draft_journal(id) FROM public.journal_entries WHERE status = 'draft';

-- Reversal.
SELECT public.reverse_journal(id, '2026-04-15', 'Capital entry corrected')
FROM public.journal_entries WHERE description = 'Capital introduced';

DO $$
DECLARE
  v_status text;
  v_links integer;
BEGIN
  SELECT status INTO v_status FROM public.journal_entries WHERE description = 'Capital introduced';
  IF v_status <> 'reversed' THEN
    RAISE EXCEPTION 'original journal was not marked reversed';
  END IF;
  SELECT count(*) INTO v_links FROM public.journal_reversals;
  IF v_links <> 1 THEN
    RAISE EXCEPTION 'reversal link missing';
  END IF;
END;
$$;

-- Opening balances.
SELECT public.post_opening_balances(
  (SELECT company_a FROM p1),
  (SELECT id FROM public.fiscal_years WHERE company_id = (SELECT company_a FROM p1)),
  '2026-04-01',
  jsonb_build_array(
    jsonb_build_object('account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p1) AND code = '1000'), 'debit', '200.0000', 'credit', '0'),
    jsonb_build_object('account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p1) AND code = '3000'), 'debit', '0', 'credit', '200.0000')
  )
);

DO $$
BEGIN
  BEGIN
    PERFORM public.post_opening_balances(
      (SELECT company_a FROM p1),
      (SELECT id FROM public.fiscal_years WHERE company_id = (SELECT company_a FROM p1)),
      '2026-04-01',
      jsonb_build_array(
        jsonb_build_object('account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p1) AND code = '1000'), 'debit', '1', 'credit', '0'),
        jsonb_build_object('account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p1) AND code = '3000'), 'debit', '0', 'credit', '1')
      )
    );
    RAISE EXCEPTION 'duplicate opening balance should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'duplicate opening balance should have failed' THEN RAISE; END IF;
  END;
END;
$$;

-- A May sale so the trial balance has period movement after April opening.
INSERT INTO public.journal_entries (company_id, journal_date, description, created_by)
VALUES ((SELECT company_a FROM p1), '2026-05-05', 'May sale', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');
INSERT INTO public.journal_lines (company_id, journal_id, line_number, account_id, debit, credit)
SELECT (SELECT company_a FROM p1), je.id, 1, a.id, 80, 0
FROM public.journal_entries je
JOIN public.chart_of_accounts a ON a.company_id = je.company_id AND a.code = '1000'
WHERE je.description = 'May sale';
INSERT INTO public.journal_lines (company_id, journal_id, line_number, account_id, debit, credit)
SELECT (SELECT company_a FROM p1), je.id, 2, a.id, 0, 80
FROM public.journal_entries je
JOIN public.chart_of_accounts a ON a.company_id = je.company_id AND a.code = '4000'
WHERE je.description = 'May sale';
SELECT public.post_journal(id) FROM public.journal_entries WHERE description = 'May sale';

DO $$
DECLARE
  v_debit numeric(20,4);
  v_credit numeric(20,4);
  v_cash_close_debit numeric(20,4);
  v_gl integer;
BEGIN
  SELECT COALESCE(sum(closing_debit), 0), COALESCE(sum(closing_credit), 0)
    INTO v_debit, v_credit
  FROM public.trial_balance(
    (SELECT company_a FROM p1),
    NULL,
    (SELECT id FROM public.fiscal_periods WHERE company_id = (SELECT company_a FROM p1) AND period_number = 2),
    NULL
  );
  IF v_debit <> v_credit THEN
    RAISE EXCEPTION 'trial balance does not balance: % %', v_debit, v_credit;
  END IF;

  SELECT closing_debit INTO v_cash_close_debit
  FROM public.trial_balance(
    (SELECT company_a FROM p1),
    NULL,
    (SELECT id FROM public.fiscal_periods WHERE company_id = (SELECT company_a FROM p1) AND period_number = 2),
    NULL
  )
  WHERE account_code = '1000';
  -- April: +1000 capital, -1000 reversal, +200 opening. May: +80 sale. Cash close = 280.
  IF v_cash_close_debit <> 280.0000 THEN
    RAISE EXCEPTION 'cash closing debit expected 280, got %', v_cash_close_debit;
  END IF;

  SELECT count(*) INTO v_gl
  FROM public.general_ledger(
    (SELECT company_a FROM p1),
    (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p1) AND code = '1000'),
    NULL, NULL, NULL,
    (SELECT id FROM public.fiscal_periods WHERE company_id = (SELECT company_a FROM p1) AND period_number = 2),
    NULL, NULL
  );
  IF v_gl <> 1 THEN
    RAISE EXCEPTION 'May general ledger for cash expected 1 movement, got %', v_gl;
  END IF;
END;
$$;

-- Used account cannot be deleted.
DO $$
BEGIN
  BEGIN
    DELETE FROM public.chart_of_accounts
    WHERE company_id = (SELECT company_a FROM p1) AND code = '1000';
    RAISE EXCEPTION 'used account delete should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'used account delete should have failed' THEN RAISE; END IF;
  END;
END;
$$;

-- Period close rejects unposted journals, then succeeds after cancel.
INSERT INTO public.journal_entries (company_id, journal_date, description, created_by)
VALUES ((SELECT company_a FROM p1), '2026-04-18', 'Still draft', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');

DO $$
BEGIN
  BEGIN
    PERFORM public.close_fiscal_period(id)
    FROM public.fiscal_periods
    WHERE company_id = (SELECT company_a FROM p1) AND period_number = 1;
    RAISE EXCEPTION 'close with draft should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'close with draft should have failed' THEN RAISE; END IF;
  END;
END;
$$;

SELECT public.cancel_draft_journal(id) FROM public.journal_entries WHERE description = 'Still draft';
SELECT public.close_fiscal_period(id)
FROM public.fiscal_periods
WHERE company_id = (SELECT company_a FROM p1) AND period_number = 1;

INSERT INTO public.journal_entries (company_id, journal_date, description, created_by)
VALUES ((SELECT company_a FROM p1), '2026-04-22', 'After close', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');
INSERT INTO public.journal_lines (company_id, journal_id, line_number, account_id, debit, credit)
SELECT (SELECT company_a FROM p1), je.id, 1, a.id, 15, 0
FROM public.journal_entries je
JOIN public.chart_of_accounts a ON a.company_id = je.company_id AND a.code = '5000'
WHERE je.description = 'After close';
INSERT INTO public.journal_lines (company_id, journal_id, line_number, account_id, debit, credit)
SELECT (SELECT company_a FROM p1), je.id, 2, a.id, 0, 15
FROM public.journal_entries je
JOIN public.chart_of_accounts a ON a.company_id = je.company_id AND a.code = '1000'
WHERE je.description = 'After close';

DO $$
BEGIN
  BEGIN
    PERFORM public.post_journal(id) FROM public.journal_entries WHERE description = 'After close';
    RAISE EXCEPTION 'closed period posting should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'closed period posting should have failed' THEN RAISE; END IF;
  END;
END;
$$;

-- Accountant cannot reopen; owner can.
-- Current user is owner, so reopen succeeds after the closed-period check.
SELECT public.reopen_fiscal_period(id)
FROM public.fiscal_periods
WHERE company_id = (SELECT company_a FROM p1) AND period_number = 1;

-- Permission separation and accounting integrity after hardening.
RESET ROLE;

INSERT INTO public.roles (code, name, description) VALUES
  ('opening_clerk', 'Opening clerk', 'Test role with opening balance permission only'),
  ('reversal_clerk', 'Reversal clerk', 'Test role with reversal permission only'),
  ('close_clerk', 'Close clerk', 'Test role with period close permission only');

INSERT INTO public.role_permissions (role_code, permission_code) VALUES
  ('opening_clerk', 'opening_balance.post'),
  ('opening_clerk', 'report.read'),
  ('reversal_clerk', 'journal.reverse'),
  ('reversal_clerk', 'journal.read'),
  ('close_clerk', 'period.close'),
  ('close_clerk', 'period.read');

INSERT INTO auth.users (id, email, raw_user_meta_data) VALUES
  ('abababab-abab-abab-abab-abababababab', 'opening@example.test', '{"full_name":"Opening"}'),
  ('acacacac-acac-acac-acac-acacacacacac', 'reversal@example.test', '{"full_name":"Reversal"}'),
  ('adadadad-adad-adad-adad-adadadadadad', 'closer@example.test', '{"full_name":"Closer"}');

INSERT INTO public.memberships (company_id, user_id, role_code, status)
SELECT company_a, 'abababab-abab-abab-abab-abababababab'::uuid, 'opening_clerk', 'active' FROM p1
UNION ALL
SELECT company_a, 'acacacac-acac-acac-acac-acacacacacac'::uuid, 'reversal_clerk', 'active' FROM p1
UNION ALL
SELECT company_a, 'adadadad-adad-adad-adad-adadadadadad'::uuid, 'close_clerk', 'active' FROM p1;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', false);

INSERT INTO public.journal_entries (company_id, journal_date, description, source_type, created_by)
VALUES ((SELECT company_a FROM p1), '2026-04-01', 'Manual opening draft', 'opening_balance', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');

DO $$
BEGIN
  BEGIN
    PERFORM public.post_journal(id) FROM public.journal_entries WHERE description = 'Manual opening draft';
    RAISE EXCEPTION 'manual post of an opening journal should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'manual post of an opening journal should have failed' THEN RAISE; END IF;
  END;
END;
$$;
SELECT public.cancel_draft_journal(id) FROM public.journal_entries WHERE description = 'Manual opening draft';

RESET ROLE;
ALTER TABLE p1 ADD COLUMN may_sale_id uuid;
UPDATE p1 SET may_sale_id = (
  SELECT id FROM public.journal_entries WHERE company_id = company_a AND description = 'May sale'
);
GRANT SELECT ON p1 TO authenticated;
SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', 'abababab-abab-abab-abab-abababababab', false);
DO $$
BEGIN
  BEGIN
    PERFORM public.post_journal((SELECT may_sale_id FROM p1));
    RAISE EXCEPTION 'opening clerk manual post should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'opening clerk manual post should have failed' THEN RAISE; END IF;
  END;
  BEGIN
    PERFORM public.post_opening_balances(
      (SELECT company_a FROM p1),
      (SELECT id FROM public.fiscal_years WHERE company_id = (SELECT company_a FROM p1)),
      '2026-04-02',
      jsonb_build_array(
        jsonb_build_object('account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p1) AND code = '1000'), 'debit', '1', 'credit', '0'),
        jsonb_build_object('account_id', (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p1) AND code = '3000'), 'debit', '0', 'credit', '1')
      )
    );
    RAISE EXCEPTION 'opening balance on the wrong date should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'opening balance on the wrong date should have failed' THEN RAISE; END IF;
  END;
END;
$$;

SELECT set_config('request.jwt.claim.sub', 'acacacac-acac-acac-acac-acacacacacac', false);
SELECT public.reverse_journal((SELECT may_sale_id FROM p1), '2026-05-06', 'May sale reversed by reversal clerk');
SELECT set_config('request.jwt.claim.sub', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', false);

DO $$
DECLARE
  v_cash numeric(20,4);
  v_debit numeric(20,4);
  v_credit numeric(20,4);
  v_opening numeric(20,4);
  v_closing numeric(20,4);
BEGIN
  SELECT COALESCE(sum(closing_debit), 0), COALESCE(sum(closing_credit), 0)
    INTO v_debit, v_credit
  FROM public.trial_balance(
    (SELECT company_a FROM p1),
    '2026-05-31',
    NULL,
    NULL
  );
  IF v_debit <> v_credit THEN
    RAISE EXCEPTION 'as-of trial balance does not balance: % %', v_debit, v_credit;
  END IF;

  SELECT closing_debit INTO v_cash
  FROM public.trial_balance((SELECT company_a FROM p1), '2026-05-31', NULL, NULL)
  WHERE account_code = '1000';
  IF v_cash <> 200.0000 THEN
    RAISE EXCEPTION 'cash after reversing the May sale expected 200, got %', v_cash;
  END IF;

  SELECT opening_balance, closing_balance
    INTO v_opening, v_closing
  FROM public.general_ledger(
    (SELECT company_a FROM p1),
    (SELECT id FROM public.chart_of_accounts WHERE company_id = (SELECT company_a FROM p1) AND code = '1000'),
    NULL, NULL, NULL,
    (SELECT id FROM public.fiscal_periods WHERE company_id = (SELECT company_a FROM p1) AND period_number = 2),
    NULL, NULL
  )
  ORDER BY journal_date DESC, journal_number DESC
  LIMIT 1;

  IF v_opening <> 200.0000 OR v_closing <> 200.0000 THEN
    RAISE EXCEPTION 'May cash ledger expected opening and closing 200, got % %', v_opening, v_closing;
  END IF;
END;
$$;

SELECT set_config('request.jwt.claim.sub', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', false);
SELECT public.cancel_draft_journal(id) FROM public.journal_entries WHERE description = 'After close';
SELECT public.close_fiscal_period(id)
FROM public.fiscal_periods
WHERE company_id = (SELECT company_a FROM p1) AND period_number = 1;

SELECT set_config('request.jwt.claim.sub', 'adadadad-adad-adad-adad-adadadadadad', false);
DO $$
BEGIN
  BEGIN
    PERFORM public.reopen_fiscal_period(
      (SELECT id FROM public.fiscal_periods WHERE company_id = (SELECT company_a FROM p1) AND period_number = 1)
    );
    RAISE EXCEPTION 'close clerk reopen should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'close clerk reopen should have failed' THEN RAISE; END IF;
  END;
END;
$$;

SELECT set_config('request.jwt.claim.sub', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', false);
DO $$
BEGIN
  BEGIN
    PERFORM public.general_ledger((SELECT company_b FROM p1), NULL, NULL, NULL, NULL, NULL, NULL, NULL);
    -- Company B owner may read company B. The isolation check is company A reading company B.
  END;
END;
$$;

SELECT set_config('request.jwt.claim.sub', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', false);
DO $$
BEGIN
  BEGIN
    PERFORM count(*) FROM public.general_ledger(
      (SELECT company_b FROM p1), NULL, NULL, NULL, NULL, NULL, NULL, NULL
    );
    RAISE EXCEPTION 'cross-company ledger should have failed';
  EXCEPTION WHEN others THEN
    IF SQLERRM = 'cross-company ledger should have failed' THEN RAISE; END IF;
  END;
END;
$$;

-- Cross-company journal read isolation.
DO $$
DECLARE
  v_visible integer;
BEGIN
  SELECT count(*) INTO v_visible
  FROM public.journal_entries
  WHERE company_id = (SELECT company_b FROM p1);
  IF v_visible <> 0 THEN
    RAISE EXCEPTION 'company A could read company B journals';
  END IF;
END;
$$;

RESET ROLE;
