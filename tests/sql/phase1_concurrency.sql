-- Concurrent posting of one draft journal. Exactly one attempt may succeed.
\set ON_ERROR_STOP on

SELECT set_config('request.jwt.claim.sub', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', false);
SET ROLE authenticated;

INSERT INTO public.journal_entries (id, company_id, journal_date, description, created_by)
VALUES (
  'dddddddd-dddd-dddd-dddd-dddddddddddd',
  (SELECT id FROM public.companies WHERE legal_name = 'Phase One A'),
  '2026-05-06',
  'Concurrent post',
  'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
);

INSERT INTO public.journal_lines (company_id, journal_id, line_number, account_id, debit, credit)
SELECT company_id, 'dddddddd-dddd-dddd-dddd-dddddddddddd', 1, id, 12, 0
FROM public.chart_of_accounts
WHERE company_id = (SELECT id FROM public.companies WHERE legal_name = 'Phase One A') AND code = '1000';

INSERT INTO public.journal_lines (company_id, journal_id, line_number, account_id, debit, credit)
SELECT company_id, 'dddddddd-dddd-dddd-dddd-dddddddddddd', 2, id, 0, 12
FROM public.chart_of_accounts
WHERE company_id = (SELECT id FROM public.companies WHERE legal_name = 'Phase One A') AND code = '4000';
