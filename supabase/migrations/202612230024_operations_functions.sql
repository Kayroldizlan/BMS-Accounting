-- Operations posting and reports. Journals post only through post_journal_authorized.

CREATE OR REPLACE FUNCTION public.ops_account_id(p_company_id uuid, p_code text)
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT id FROM public.chart_of_accounts
  WHERE company_id = p_company_id AND code = p_code
  LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION public.ensure_default_chart(p_company_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_cash uuid;
  v_bank uuid;
  v_ar uuid;
  v_ar_adv uuid;
  v_inventory uuid;
  v_input_tax uuid;
  v_asset uuid;
  v_accum uuid;
  v_ap uuid;
  v_ap_adv uuid;
  v_output_tax uuid;
  v_capital uuid;
  v_drawings uuid;
  v_opening uuid;
  v_revenue uuid;
  v_other uuid;
  v_cogs uuid;
  v_expense uuid;
  v_dep uuid;
  v_loan uuid;
BEGIN
  PERFORM public.require_permission(p_company_id, 'account.manage');

  IF NOT EXISTS (SELECT 1 FROM public.chart_of_accounts WHERE company_id = p_company_id) THEN
    INSERT INTO public.chart_of_accounts (company_id, code, name, account_type_code, normal_balance, is_system, is_postable) VALUES
      (p_company_id, '1000', 'Tunai', 'current_asset', 'debit', true, true),
      (p_company_id, '1100', 'Bank', 'bank', 'debit', true, true),
      (p_company_id, '1200', 'Penghutang', 'receivable', 'debit', true, true),
      (p_company_id, '1250', 'Pendahuluan pelanggan', 'current_liability', 'credit', true, true),
      (p_company_id, '1300', 'Inventori', 'current_asset', 'debit', true, true),
      (p_company_id, '1400', 'Cukai input', 'current_asset', 'debit', true, true),
      (p_company_id, '1500', 'Aset tetap', 'non_current_asset', 'debit', true, true),
      (p_company_id, '1510', 'Susut nilai terkumpul', 'non_current_asset', 'credit', true, true),
      (p_company_id, '2000', 'Pemiutang', 'payable', 'credit', true, true),
      (p_company_id, '2050', 'Pendahuluan pembekal', 'current_asset', 'debit', true, true),
      (p_company_id, '2100', 'Cukai output', 'current_liability', 'credit', true, true),
      (p_company_id, '2200', 'Pinjaman', 'non_current_liability', 'credit', true, true),
      (p_company_id, '3000', 'Modal', 'equity', 'credit', true, true),
      (p_company_id, '3100', 'Ambilan', 'equity', 'debit', true, true),
      (p_company_id, '3200', 'Ekuiti pembukaan', 'equity', 'credit', true, true),
      (p_company_id, '4000', 'Jualan', 'operating_revenue', 'credit', true, true),
      (p_company_id, '4100', 'Pendapatan lain', 'other_income', 'credit', true, true),
      (p_company_id, '5000', 'Kos jualan', 'cost_of_sales', 'debit', true, true),
      (p_company_id, '6000', 'Perbelanjaan operasi', 'operating_expense', 'debit', true, true),
      (p_company_id, '6100', 'Susut nilai', 'operating_expense', 'debit', true, true);
  END IF;

  v_cash := public.ops_account_id(p_company_id, '1000');
  v_bank := public.ops_account_id(p_company_id, '1100');
  v_ar := public.ops_account_id(p_company_id, '1200');
  v_ar_adv := public.ops_account_id(p_company_id, '1250');
  v_inventory := public.ops_account_id(p_company_id, '1300');
  v_input_tax := public.ops_account_id(p_company_id, '1400');
  v_asset := public.ops_account_id(p_company_id, '1500');
  v_accum := public.ops_account_id(p_company_id, '1510');
  v_ap := public.ops_account_id(p_company_id, '2000');
  v_ap_adv := public.ops_account_id(p_company_id, '2050');
  v_output_tax := public.ops_account_id(p_company_id, '2100');
  v_loan := public.ops_account_id(p_company_id, '2200');
  v_capital := public.ops_account_id(p_company_id, '3000');
  v_drawings := public.ops_account_id(p_company_id, '3100');
  v_opening := public.ops_account_id(p_company_id, '3200');
  v_revenue := public.ops_account_id(p_company_id, '4000');
  v_other := public.ops_account_id(p_company_id, '4100');
  v_cogs := public.ops_account_id(p_company_id, '5000');
  v_expense := public.ops_account_id(p_company_id, '6000');
  v_dep := public.ops_account_id(p_company_id, '6100');

  IF v_cash IS NULL OR v_bank IS NULL OR v_ar IS NULL OR v_ap IS NULL THEN
    RAISE EXCEPTION 'default chart accounts are incomplete';
  END IF;

  INSERT INTO public.ops_settings (
    company_id, cash_account_id, bank_account_id, inventory_account_id, cogs_account_id,
    revenue_account_id, expense_account_id, capital_account_id, drawings_account_id,
    other_income_account_id, asset_account_id, accum_dep_account_id, dep_expense_account_id, loan_account_id
  ) VALUES (
    p_company_id, v_cash, v_bank, v_inventory, v_cogs, v_revenue, v_expense, v_capital, v_drawings,
    v_other, v_asset, v_accum, v_dep, v_loan
  )
  ON CONFLICT (company_id) DO NOTHING;

  IF NOT EXISTS (SELECT 1 FROM public.ar_settings WHERE company_id = p_company_id)
     AND public.has_permission(p_company_id, 'settings.manage') THEN
    PERFORM public.configure_ar_settings(
      p_company_id, v_ar, v_revenue, v_bank, v_ar_adv, v_opening, v_output_tax, v_cash, NULL, NULL
    );
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.ap_settings WHERE company_id = p_company_id)
     AND public.has_permission(p_company_id, 'ap.settings.manage') THEN
    PERFORM public.configure_ap_settings(
      p_company_id, v_ap, v_ap_adv, v_bank, v_opening, v_input_tax, v_cash, NULL, NULL
    );
  END IF;

  PERFORM public.write_audit(p_company_id, 'chart.ensured', 'chart_of_accounts', p_company_id::text, NULL, NULL);
END;
$$;

CREATE OR REPLACE FUNCTION public.ops_settings_for(p_company_id uuid)
RETURNS public.ops_settings
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_settings public.ops_settings%ROWTYPE;
BEGIN
  SELECT * INTO v_settings FROM public.ops_settings WHERE company_id = p_company_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'operations account mapping is missing';
  END IF;
  RETURN v_settings;
END;
$$;

CREATE OR REPLACE FUNCTION public.ops_post_journal(
  p_company_id uuid,
  p_date date,
  p_description text,
  p_source_type text,
  p_source_id uuid,
  p_permission text,
  p_lines jsonb
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_journal_id uuid;
  v_line jsonb;
  v_number integer := 1;
BEGIN
  INSERT INTO public.journal_entries (
    company_id, journal_date, description, source_type, source_id, status, created_by
  ) VALUES (
    p_company_id, p_date, p_description, p_source_type, p_source_id, 'draft', auth.uid()
  ) RETURNING id INTO v_journal_id;

  FOR v_line IN SELECT * FROM jsonb_array_elements(p_lines)
  LOOP
    IF COALESCE((v_line->>'debit')::numeric, 0) = 0 AND COALESCE((v_line->>'credit')::numeric, 0) = 0 THEN
      CONTINUE;
    END IF;
    INSERT INTO public.journal_lines (
      company_id, journal_id, line_number, account_id, description, debit, credit
    ) VALUES (
      p_company_id,
      v_journal_id,
      v_number,
      (v_line->>'account_id')::uuid,
      COALESCE(v_line->>'description', p_description),
      COALESCE((v_line->>'debit')::numeric, 0),
      COALESCE((v_line->>'credit')::numeric, 0)
    );
    v_number := v_number + 1;
  END LOOP;

  PERFORM public.post_journal_authorized(v_journal_id, p_permission, p_source_type);
  RETURN v_journal_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_product(
  p_company_id uuid,
  p_sku text,
  p_name text,
  p_product_type text,
  p_sale_price numeric,
  p_cost_price numeric,
  p_track_stock boolean
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid;
BEGIN
  PERFORM public.require_permission(p_company_id, 'inventory.manage');
  INSERT INTO public.products (
    company_id, sku, name, product_type, sale_price, cost_price, track_stock
  ) VALUES (
    p_company_id, trim(p_sku), trim(p_name), p_product_type, p_sale_price, p_cost_price,
    CASE WHEN p_product_type = 'service' THEN false ELSE p_track_stock END
  ) RETURNING id INTO v_id;
  PERFORM public.write_audit(p_company_id, 'product.created', 'product', v_id::text, NULL, NULL);
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.post_stock_movement(
  p_company_id uuid,
  p_product_id uuid,
  p_date date,
  p_movement_type text,
  p_quantity numeric,
  p_unit_cost numeric,
  p_reference text DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_product public.products%ROWTYPE;
  v_settings public.ops_settings%ROWTYPE;
  v_id uuid;
  v_qty numeric(20,4);
  v_journal uuid;
  v_amount numeric(20,4);
BEGIN
  PERFORM public.require_permission(p_company_id, 'inventory.manage');
  SELECT * INTO v_product FROM public.products WHERE id = p_product_id FOR UPDATE;
  IF NOT FOUND OR v_product.company_id <> p_company_id THEN
    RAISE EXCEPTION 'product does not belong to this company';
  END IF;
  IF NOT v_product.track_stock THEN
    RAISE EXCEPTION 'product does not track stock';
  END IF;

  v_qty := CASE
    WHEN p_movement_type IN ('issue', 'sale') THEN -abs(p_quantity)
    WHEN p_movement_type = 'adjustment' THEN p_quantity
    ELSE abs(p_quantity)
  END;
  IF v_product.quantity_on_hand + v_qty < 0 THEN
    RAISE EXCEPTION 'stock cannot go negative';
  END IF;

  INSERT INTO public.stock_movements (
    company_id, product_id, movement_date, movement_type, quantity, unit_cost, reference, status, created_by
  ) VALUES (
    p_company_id, p_product_id, p_date, p_movement_type, v_qty, COALESCE(p_unit_cost, v_product.cost_price),
    p_reference, 'draft', auth.uid()
  ) RETURNING id INTO v_id;

  v_settings := public.ops_settings_for(p_company_id);
  v_amount := round(abs(v_qty) * COALESCE(p_unit_cost, v_product.cost_price), 4);

  IF p_movement_type = 'receipt' AND v_amount > 0 THEN
    v_journal := public.ops_post_journal(
      p_company_id, p_date, 'Stock receipt ' || v_product.sku, 'stock_receipt', v_id, 'inventory.manage',
      jsonb_build_array(
        jsonb_build_object('account_id', v_settings.inventory_account_id, 'debit', v_amount, 'credit', 0),
        jsonb_build_object('account_id', v_settings.cash_account_id, 'debit', 0, 'credit', v_amount)
      )
    );
  ELSIF p_movement_type IN ('issue', 'sale') AND v_amount > 0 THEN
    v_journal := public.ops_post_journal(
      p_company_id, p_date, 'Stock issue ' || v_product.sku, 'stock_adjustment', v_id, 'inventory.manage',
      jsonb_build_array(
        jsonb_build_object('account_id', v_settings.cogs_account_id, 'debit', v_amount, 'credit', 0),
        jsonb_build_object('account_id', v_settings.inventory_account_id, 'debit', 0, 'credit', v_amount)
      )
    );
  ELSIF p_movement_type = 'adjustment' AND v_amount > 0 THEN
    IF v_qty > 0 THEN
      v_journal := public.ops_post_journal(
        p_company_id, p_date, 'Stock adjustment ' || v_product.sku, 'stock_adjustment', v_id, 'inventory.manage',
        jsonb_build_array(
          jsonb_build_object('account_id', v_settings.inventory_account_id, 'debit', v_amount, 'credit', 0),
          jsonb_build_object('account_id', v_settings.cogs_account_id, 'debit', 0, 'credit', v_amount)
        )
      );
    ELSE
      v_journal := public.ops_post_journal(
        p_company_id, p_date, 'Stock adjustment ' || v_product.sku, 'stock_adjustment', v_id, 'inventory.manage',
        jsonb_build_array(
          jsonb_build_object('account_id', v_settings.cogs_account_id, 'debit', v_amount, 'credit', 0),
          jsonb_build_object('account_id', v_settings.inventory_account_id, 'debit', 0, 'credit', v_amount)
        )
      );
    END IF;
  END IF;

  UPDATE public.products SET quantity_on_hand = quantity_on_hand + v_qty WHERE id = p_product_id;
  UPDATE public.stock_movements
  SET status = 'posted', journal_id = v_journal, posted_at = now()
  WHERE id = v_id;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_cash_sale(
  p_company_id uuid,
  p_date date,
  p_method text,
  p_description text,
  p_amount numeric,
  p_product_id uuid DEFAULT NULL,
  p_quantity numeric DEFAULT NULL
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid;
BEGIN
  PERFORM public.require_permission(p_company_id, 'ops.cash_sale.post');
  INSERT INTO public.cash_sales (
    company_id, sale_date, method, description, amount, product_id, quantity, created_by
  ) VALUES (
    p_company_id, p_date, p_method, trim(p_description), p_amount, p_product_id, p_quantity, auth.uid()
  ) RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.post_cash_sale(p_sale_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_sale public.cash_sales%ROWTYPE;
  v_settings public.ops_settings%ROWTYPE;
  v_cash uuid;
  v_journal uuid;
BEGIN
  SELECT * INTO v_sale FROM public.cash_sales WHERE id = p_sale_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'cash sale not found'; END IF;
  PERFORM public.require_permission(v_sale.company_id, 'ops.cash_sale.post');
  IF v_sale.status <> 'draft' THEN RAISE EXCEPTION 'only a draft cash sale can be posted'; END IF;
  v_settings := public.ops_settings_for(v_sale.company_id);
  v_cash := CASE WHEN v_sale.method = 'cash' THEN v_settings.cash_account_id ELSE v_settings.bank_account_id END;
  v_journal := public.ops_post_journal(
    v_sale.company_id, v_sale.sale_date, v_sale.description, 'cash_sale', v_sale.id, 'ops.cash_sale.post',
    jsonb_build_array(
      jsonb_build_object('account_id', v_cash, 'debit', v_sale.amount, 'credit', 0),
      jsonb_build_object('account_id', v_settings.revenue_account_id, 'debit', 0, 'credit', v_sale.amount)
    )
  );
  IF v_sale.product_id IS NOT NULL AND v_sale.quantity IS NOT NULL THEN
    PERFORM public.post_stock_movement(
      v_sale.company_id, v_sale.product_id, v_sale.sale_date, 'sale', v_sale.quantity, NULL, v_sale.id::text
    );
  END IF;
  UPDATE public.cash_sales
  SET status = 'posted',
      sale_number = public.next_document_number(v_sale.company_id, 'cash_sale', 'CS-'),
      journal_id = v_journal,
      posted_at = now()
  WHERE id = v_sale.id;
  RETURN v_journal;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_expense(
  p_company_id uuid,
  p_date date,
  p_payee text,
  p_description text,
  p_amount numeric,
  p_method text,
  p_expense_account_id uuid,
  p_document_kind text DEFAULT 'expense'
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid;
BEGIN
  PERFORM public.require_permission(p_company_id, 'ops.expense.create');
  INSERT INTO public.expenses (
    company_id, expense_date, payee, description, amount, method, expense_account_id, document_kind, created_by
  ) VALUES (
    p_company_id, p_date, trim(p_payee), trim(p_description), p_amount, p_method, p_expense_account_id, p_document_kind, auth.uid()
  ) RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.post_expense(p_expense_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_expense public.expenses%ROWTYPE;
  v_settings public.ops_settings%ROWTYPE;
  v_cash uuid;
  v_journal uuid;
  v_source text;
BEGIN
  SELECT * INTO v_expense FROM public.expenses WHERE id = p_expense_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'expense not found'; END IF;
  PERFORM public.require_permission(v_expense.company_id, 'ops.expense.post');
  IF v_expense.status <> 'draft' THEN RAISE EXCEPTION 'only a draft expense can be posted'; END IF;
  v_settings := public.ops_settings_for(v_expense.company_id);
  v_cash := CASE WHEN v_expense.method = 'cash' THEN v_settings.cash_account_id ELSE v_settings.bank_account_id END;
  v_source := CASE WHEN v_expense.document_kind = 'voucher' THEN 'payment_voucher' ELSE 'expense' END;
  v_journal := public.ops_post_journal(
    v_expense.company_id, v_expense.expense_date, v_expense.description, v_source, v_expense.id, 'ops.expense.post',
    jsonb_build_array(
      jsonb_build_object('account_id', v_expense.expense_account_id, 'debit', v_expense.amount, 'credit', 0),
      jsonb_build_object('account_id', v_cash, 'debit', 0, 'credit', v_expense.amount)
    )
  );
  UPDATE public.expenses
  SET status = 'posted',
      expense_number = public.next_document_number(v_expense.company_id, v_source, CASE WHEN v_source = 'payment_voucher' THEN 'PV-' ELSE 'EX-' END),
      journal_id = v_journal,
      posted_at = now()
  WHERE id = v_expense.id;
  RETURN v_journal;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_cash_transfer(
  p_company_id uuid,
  p_date date,
  p_from uuid,
  p_to uuid,
  p_amount numeric,
  p_description text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid;
BEGIN
  PERFORM public.require_permission(p_company_id, 'ops.transfer.post');
  INSERT INTO public.cash_transfers (
    company_id, transfer_date, from_account_id, to_account_id, amount, description, created_by
  ) VALUES (
    p_company_id, p_date, p_from, p_to, p_amount, COALESCE(p_description, ''), auth.uid()
  ) RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.post_cash_transfer(p_transfer_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_transfer public.cash_transfers%ROWTYPE;
  v_journal uuid;
BEGIN
  SELECT * INTO v_transfer FROM public.cash_transfers WHERE id = p_transfer_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'transfer not found'; END IF;
  PERFORM public.require_permission(v_transfer.company_id, 'ops.transfer.post');
  IF v_transfer.status <> 'draft' THEN RAISE EXCEPTION 'only a draft transfer can be posted'; END IF;
  v_journal := public.ops_post_journal(
    v_transfer.company_id, v_transfer.transfer_date, v_transfer.description, 'cash_transfer', v_transfer.id, 'ops.transfer.post',
    jsonb_build_array(
      jsonb_build_object('account_id', v_transfer.to_account_id, 'debit', v_transfer.amount, 'credit', 0),
      jsonb_build_object('account_id', v_transfer.from_account_id, 'debit', 0, 'credit', v_transfer.amount)
    )
  );
  UPDATE public.cash_transfers
  SET status = 'posted',
      transfer_number = public.next_document_number(v_transfer.company_id, 'cash_transfer', 'TR-'),
      journal_id = v_journal,
      posted_at = now()
  WHERE id = v_transfer.id;
  RETURN v_journal;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_equity_event(
  p_company_id uuid,
  p_date date,
  p_event_type text,
  p_amount numeric,
  p_method text,
  p_description text
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid;
BEGIN
  PERFORM public.require_permission(p_company_id, 'ops.equity.post');
  INSERT INTO public.equity_events (
    company_id, event_date, event_type, amount, method, description, created_by
  ) VALUES (
    p_company_id, p_date, p_event_type, p_amount, p_method, trim(p_description), auth.uid()
  ) RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.post_equity_event(p_event_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_event public.equity_events%ROWTYPE;
  v_settings public.ops_settings%ROWTYPE;
  v_cash uuid;
  v_other uuid;
  v_debit uuid;
  v_credit uuid;
  v_source text;
  v_journal uuid;
BEGIN
  SELECT * INTO v_event FROM public.equity_events WHERE id = p_event_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'equity event not found'; END IF;
  PERFORM public.require_permission(v_event.company_id, 'ops.equity.post');
  IF v_event.status <> 'draft' THEN RAISE EXCEPTION 'only a draft equity event can be posted'; END IF;
  v_settings := public.ops_settings_for(v_event.company_id);
  v_cash := CASE WHEN v_event.method = 'cash' THEN v_settings.cash_account_id ELSE v_settings.bank_account_id END;

  IF v_event.event_type = 'capital' THEN
    v_debit := v_cash; v_credit := v_settings.capital_account_id; v_source := 'equity_event';
  ELSIF v_event.event_type = 'drawing' THEN
    v_debit := v_settings.drawings_account_id; v_credit := v_cash; v_source := 'equity_event';
  ELSIF v_event.event_type = 'loan_in' THEN
    v_debit := v_cash; v_credit := v_settings.loan_account_id; v_source := 'loan_event';
  ELSIF v_event.event_type = 'loan_repay' THEN
    v_debit := v_settings.loan_account_id; v_credit := v_cash; v_source := 'loan_event';
  ELSE
    v_other := v_settings.other_income_account_id;
    v_debit := v_cash; v_credit := v_other; v_source := 'other_income';
  END IF;

  v_journal := public.ops_post_journal(
    v_event.company_id, v_event.event_date, v_event.description, v_source, v_event.id, 'ops.equity.post',
    jsonb_build_array(
      jsonb_build_object('account_id', v_debit, 'debit', v_event.amount, 'credit', 0),
      jsonb_build_object('account_id', v_credit, 'debit', 0, 'credit', v_event.amount)
    )
  );
  UPDATE public.equity_events
  SET status = 'posted',
      event_number = public.next_document_number(v_event.company_id, 'equity_event', 'EQ-'),
      journal_id = v_journal,
      posted_at = now()
  WHERE id = v_event.id;
  RETURN v_journal;
END;
$$;

CREATE OR REPLACE FUNCTION public.create_fixed_asset(
  p_company_id uuid,
  p_code text,
  p_name text,
  p_acquired_on date,
  p_cost numeric,
  p_residual numeric,
  p_life_months integer
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid;
BEGIN
  PERFORM public.require_permission(p_company_id, 'ops.asset.manage');
  INSERT INTO public.fixed_assets (
    company_id, asset_code, name, acquired_on, cost, residual_value, useful_life_months, created_by
  ) VALUES (
    p_company_id, trim(p_code), trim(p_name), p_acquired_on, p_cost, COALESCE(p_residual, 0), p_life_months, auth.uid()
  ) RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.post_fixed_asset(p_asset_id uuid, p_method text DEFAULT 'bank')
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_asset public.fixed_assets%ROWTYPE;
  v_settings public.ops_settings%ROWTYPE;
  v_cash uuid;
  v_journal uuid;
BEGIN
  SELECT * INTO v_asset FROM public.fixed_assets WHERE id = p_asset_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'asset not found'; END IF;
  PERFORM public.require_permission(v_asset.company_id, 'ops.asset.manage');
  IF v_asset.status <> 'draft' THEN RAISE EXCEPTION 'only a draft asset can be posted'; END IF;
  v_settings := public.ops_settings_for(v_asset.company_id);
  v_cash := CASE WHEN p_method = 'cash' THEN v_settings.cash_account_id ELSE v_settings.bank_account_id END;
  v_journal := public.ops_post_journal(
    v_asset.company_id, v_asset.acquired_on, v_asset.name, 'fixed_asset', v_asset.id, 'ops.asset.manage',
    jsonb_build_array(
      jsonb_build_object('account_id', v_settings.asset_account_id, 'debit', v_asset.cost, 'credit', 0),
      jsonb_build_object('account_id', v_cash, 'debit', 0, 'credit', v_asset.cost)
    )
  );
  UPDATE public.fixed_assets SET status = 'posted', journal_id = v_journal WHERE id = v_asset.id;
  RETURN v_journal;
END;
$$;

CREATE OR REPLACE FUNCTION public.post_asset_depreciation(p_asset_id uuid, p_date date, p_amount numeric)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_asset public.fixed_assets%ROWTYPE;
  v_settings public.ops_settings%ROWTYPE;
  v_journal uuid;
BEGIN
  SELECT * INTO v_asset FROM public.fixed_assets WHERE id = p_asset_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'asset not found'; END IF;
  PERFORM public.require_permission(v_asset.company_id, 'ops.asset.manage');
  IF v_asset.status <> 'posted' THEN RAISE EXCEPTION 'only a posted asset can be depreciated'; END IF;
  IF p_amount <= 0 THEN RAISE EXCEPTION 'depreciation amount must be positive'; END IF;
  v_settings := public.ops_settings_for(v_asset.company_id);
  v_journal := public.ops_post_journal(
    v_asset.company_id, p_date, 'Depreciation ' || v_asset.asset_code, 'fixed_asset', v_asset.id, 'ops.asset.manage',
    jsonb_build_array(
      jsonb_build_object('account_id', v_settings.dep_expense_account_id, 'debit', p_amount, 'credit', 0),
      jsonb_build_object('account_id', v_settings.accum_dep_account_id, 'debit', 0, 'credit', p_amount)
    )
  );
  UPDATE public.fixed_assets
  SET accumulated_depreciation = accumulated_depreciation + p_amount
  WHERE id = v_asset.id;
  RETURN v_journal;
END;
$$;

CREATE OR REPLACE FUNCTION public.account_balance_as_of(p_company_id uuid, p_account_id uuid, p_as_of date)
RETURNS numeric
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT COALESCE(SUM(jl.debit - jl.credit), 0)
  FROM public.journal_lines jl
  JOIN public.journal_entries je ON je.id = jl.journal_id
  WHERE jl.company_id = p_company_id
    AND jl.account_id = p_account_id
    AND je.status IN ('posted', 'reversed')
    AND je.journal_date <= p_as_of;
$$;

CREATE OR REPLACE FUNCTION public.post_daily_closing(
  p_company_id uuid,
  p_date date,
  p_counted numeric,
  p_notes text DEFAULT ''
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_settings public.ops_settings%ROWTYPE;
  v_book numeric(20,4);
  v_variance numeric(20,4);
  v_id uuid;
  v_journal uuid;
BEGIN
  PERFORM public.require_permission(p_company_id, 'ops.daily_close');
  v_settings := public.ops_settings_for(p_company_id);
  v_book := public.account_balance_as_of(p_company_id, v_settings.cash_account_id, p_date);
  v_variance := round(p_counted - v_book, 4);

  INSERT INTO public.daily_closings (
    company_id, closing_date, counted_cash, book_cash, variance, notes, created_by
  ) VALUES (
    p_company_id, p_date, p_counted, v_book, v_variance, COALESCE(p_notes, ''), auth.uid()
  ) RETURNING id INTO v_id;

  IF v_variance <> 0 THEN
    IF v_variance > 0 THEN
      v_journal := public.ops_post_journal(
        p_company_id, p_date, 'Daily close variance', 'daily_close', v_id, 'ops.daily_close',
        jsonb_build_array(
          jsonb_build_object('account_id', v_settings.cash_account_id, 'debit', v_variance, 'credit', 0),
          jsonb_build_object('account_id', v_settings.other_income_account_id, 'debit', 0, 'credit', v_variance)
        )
      );
    ELSE
      v_journal := public.ops_post_journal(
        p_company_id, p_date, 'Daily close variance', 'daily_close', v_id, 'ops.daily_close',
        jsonb_build_array(
          jsonb_build_object('account_id', v_settings.expense_account_id, 'debit', abs(v_variance), 'credit', 0),
          jsonb_build_object('account_id', v_settings.cash_account_id, 'debit', 0, 'credit', abs(v_variance))
        )
      );
    END IF;
    UPDATE public.daily_closings SET journal_id = v_journal WHERE id = v_id;
  END IF;

  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.add_bank_statement_line(
  p_company_id uuid,
  p_account_id uuid,
  p_date date,
  p_description text,
  p_amount numeric
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id uuid;
BEGIN
  PERFORM public.require_permission(p_company_id, 'ops.reconcile');
  INSERT INTO public.bank_statement_lines (company_id, account_id, statement_date, description, amount)
  VALUES (p_company_id, p_account_id, p_date, trim(p_description), p_amount)
  RETURNING id INTO v_id;
  RETURN v_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.match_bank_statement_line(p_line_id uuid, p_journal_line_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_line public.bank_statement_lines%ROWTYPE;
  v_journal_line public.journal_lines%ROWTYPE;
BEGIN
  SELECT * INTO v_line FROM public.bank_statement_lines WHERE id = p_line_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'statement line not found'; END IF;
  PERFORM public.require_permission(v_line.company_id, 'ops.reconcile');
  SELECT * INTO v_journal_line FROM public.journal_lines WHERE id = p_journal_line_id;
  IF NOT FOUND OR v_journal_line.company_id <> v_line.company_id OR v_journal_line.account_id <> v_line.account_id THEN
    RAISE EXCEPTION 'journal line does not match this bank account';
  END IF;
  UPDATE public.bank_statement_lines SET matched_journal_line_id = p_journal_line_id WHERE id = p_line_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.profit_and_loss(p_company_id uuid, p_from date, p_to date)
RETURNS TABLE (
  account_code text,
  account_name text,
  category text,
  amount numeric(20,4)
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  PERFORM public.require_permission(p_company_id, 'report.read');
  RETURN QUERY
  SELECT
    a.code,
    a.name,
    c.code,
    CASE
      WHEN c.normal_balance = 'credit' THEN COALESCE(SUM(jl.credit - jl.debit), 0)
      ELSE COALESCE(SUM(jl.debit - jl.credit), 0)
    END::numeric(20,4)
  FROM public.chart_of_accounts a
  JOIN public.account_types t ON t.code = a.account_type_code
  JOIN public.account_categories c ON c.code = t.category_code
  LEFT JOIN public.journal_lines jl ON jl.account_id = a.id
  LEFT JOIN public.journal_entries je ON je.id = jl.journal_id
    AND je.status IN ('posted', 'reversed')
    AND je.journal_date BETWEEN p_from AND p_to
  WHERE a.company_id = p_company_id
    AND c.statement = 'profit_and_loss'
  GROUP BY a.code, a.name, c.code, c.normal_balance
  HAVING COALESCE(SUM(CASE WHEN je.id IS NULL THEN 0 ELSE 1 END), 0) >= 0
  ORDER BY a.code;
END;
$$;

CREATE OR REPLACE FUNCTION public.balance_sheet(p_company_id uuid, p_as_of date)
RETURNS TABLE (
  account_code text,
  account_name text,
  category text,
  amount numeric(20,4)
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  PERFORM public.require_permission(p_company_id, 'report.read');
  RETURN QUERY
  SELECT
    a.code,
    a.name,
    c.code,
    CASE
      WHEN c.normal_balance = 'credit' THEN COALESCE(SUM(jl.credit - jl.debit), 0)
      ELSE COALESCE(SUM(jl.debit - jl.credit), 0)
    END::numeric(20,4)
  FROM public.chart_of_accounts a
  JOIN public.account_types t ON t.code = a.account_type_code
  JOIN public.account_categories c ON c.code = t.category_code
  LEFT JOIN public.journal_lines jl ON jl.account_id = a.id
  LEFT JOIN public.journal_entries je ON je.id = jl.journal_id
    AND je.status IN ('posted', 'reversed')
    AND je.journal_date <= p_as_of
  WHERE a.company_id = p_company_id
    AND c.statement = 'balance_sheet'
  GROUP BY a.code, a.name, c.code, c.normal_balance
  ORDER BY a.code;
END;
$$;

CREATE OR REPLACE FUNCTION public.cash_flow_statement(p_company_id uuid, p_from date, p_to date)
RETURNS TABLE (
  section text,
  amount numeric(20,4)
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_settings public.ops_settings%ROWTYPE;
BEGIN
  PERFORM public.require_permission(p_company_id, 'report.read');
  v_settings := public.ops_settings_for(p_company_id);
  RETURN QUERY
  SELECT 'opening'::text, (
    public.account_balance_as_of(p_company_id, v_settings.cash_account_id, p_from - 1)
    + public.account_balance_as_of(p_company_id, v_settings.bank_account_id, p_from - 1)
  )::numeric(20,4)
  UNION ALL
  SELECT 'movement'::text, COALESCE(SUM(jl.debit - jl.credit), 0)::numeric(20,4)
  FROM public.journal_lines jl
  JOIN public.journal_entries je ON je.id = jl.journal_id
  WHERE jl.company_id = p_company_id
    AND jl.account_id IN (v_settings.cash_account_id, v_settings.bank_account_id)
    AND je.status IN ('posted', 'reversed')
    AND je.journal_date BETWEEN p_from AND p_to
  UNION ALL
  SELECT 'closing'::text, (
    public.account_balance_as_of(p_company_id, v_settings.cash_account_id, p_to)
    + public.account_balance_as_of(p_company_id, v_settings.bank_account_id, p_to)
  )::numeric(20,4);
END;
$$;

INSERT INTO public.schema_migrations (version)
VALUES ('202612230024_operations_functions')
ON CONFLICT (version) DO NOTHING;
