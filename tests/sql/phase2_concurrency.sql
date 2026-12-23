-- Concurrent AR posting and allocation. Each pair must produce exactly one success.

SELECT set_config('request.jwt.claim.sub', 'a2000000-0000-0000-0000-000000000001', false);
SET ROLE authenticated;

SELECT public.create_sales_invoice(
  (SELECT id FROM public.companies WHERE legal_name = 'Phase Two A'),
  (SELECT id FROM public.customers WHERE customer_code = 'C001' AND company_id = (SELECT id FROM public.companies WHERE legal_name = 'Phase Two A')),
  '2026-12-23', '2027-01-22', 'MYR', 1, 'exclusive', 0,
  '[{"description":"Concurrent","quantity":"1","unit_price":"80"}]'::jsonb
);

SELECT public.create_customer_receipt(
  (SELECT id FROM public.companies WHERE legal_name = 'Phase Two A'),
  (SELECT id FROM public.customers WHERE customer_code = 'C001' AND company_id = (SELECT id FROM public.companies WHERE legal_name = 'Phase Two A')),
  '2026-12-23', 'bank', 80, 'MYR', 1
);
