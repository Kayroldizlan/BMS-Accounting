-- Operations row-level security and function grants.

DO $$
DECLARE
  t text;
BEGIN
  FOREACH t IN ARRAY ARRAY[
    'ops_settings', 'products', 'stock_movements', 'cash_sales', 'expenses',
    'cash_transfers', 'bank_statement_lines', 'daily_closings', 'fixed_assets', 'equity_events'
  ]
  LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon', t);
    EXECUTE format('GRANT SELECT ON public.%I TO authenticated', t);
  END LOOP;
END;
$$;

CREATE POLICY ops_settings_select ON public.ops_settings FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'account.read') OR public.has_permission(company_id, 'settings.manage'));
CREATE POLICY products_select ON public.products FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'inventory.read'));
CREATE POLICY stock_movements_select ON public.stock_movements FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'inventory.read'));
CREATE POLICY cash_sales_select ON public.cash_sales FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ops.cash_sale.post') OR public.has_permission(company_id, 'report.read'));
CREATE POLICY expenses_select ON public.expenses FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ops.expense.create') OR public.has_permission(company_id, 'report.read'));
CREATE POLICY cash_transfers_select ON public.cash_transfers FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ops.transfer.post') OR public.has_permission(company_id, 'report.read'));
CREATE POLICY bank_statement_lines_select ON public.bank_statement_lines FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ops.reconcile') OR public.has_permission(company_id, 'report.read'));
CREATE POLICY daily_closings_select ON public.daily_closings FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ops.daily_close') OR public.has_permission(company_id, 'report.read'));
CREATE POLICY fixed_assets_select ON public.fixed_assets FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ops.asset.manage') OR public.has_permission(company_id, 'report.read'));
CREATE POLICY equity_events_select ON public.equity_events FOR SELECT TO authenticated
  USING (public.has_permission(company_id, 'ops.equity.post') OR public.has_permission(company_id, 'report.read'));

REVOKE ALL ON FUNCTION public.ops_account_id(uuid, text) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ops_settings_for(uuid) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.ops_post_journal(uuid, date, text, text, uuid, text, jsonb) FROM PUBLIC, authenticated, anon;
REVOKE ALL ON FUNCTION public.account_balance_as_of(uuid, uuid, date) FROM PUBLIC, authenticated, anon;

GRANT EXECUTE ON FUNCTION public.ensure_default_chart(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_product(uuid, text, text, text, numeric, numeric, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.post_stock_movement(uuid, uuid, date, text, numeric, numeric, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_cash_sale(uuid, date, text, text, numeric, uuid, numeric) TO authenticated;
GRANT EXECUTE ON FUNCTION public.post_cash_sale(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_expense(uuid, date, text, text, numeric, text, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.post_expense(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_cash_transfer(uuid, date, uuid, uuid, numeric, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.post_cash_transfer(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_equity_event(uuid, date, text, numeric, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.post_equity_event(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_fixed_asset(uuid, text, text, date, numeric, numeric, integer) TO authenticated;
GRANT EXECUTE ON FUNCTION public.post_fixed_asset(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.post_asset_depreciation(uuid, date, numeric) TO authenticated;
GRANT EXECUTE ON FUNCTION public.post_daily_closing(uuid, date, numeric, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.add_bank_statement_line(uuid, uuid, date, text, numeric) TO authenticated;
GRANT EXECUTE ON FUNCTION public.match_bank_statement_line(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.profit_and_loss(uuid, date, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.balance_sheet(uuid, date) TO authenticated;
GRANT EXECUTE ON FUNCTION public.cash_flow_statement(uuid, date, date) TO authenticated;

INSERT INTO public.schema_migrations (version)
VALUES ('202612230025_operations_security')
ON CONFLICT (version) DO NOTHING;
