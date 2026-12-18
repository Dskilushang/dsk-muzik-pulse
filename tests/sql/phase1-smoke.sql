-- Read-only assertions for the disposable Supabase database.
DO $phase1_assert$
DECLARE
  v_count integer;
BEGIN
  SELECT count(*) INTO v_count
  FROM public.subscription_plans
  WHERE (code, price_minor, currency_code, billing_period, is_active) IN (
    ('start', 250000, 'AOA', 'monthly', true),
    ('viral', 1500000, 'AOA', 'monthly', true),
    ('lenda', 2500000, 'AOA', 'monthly', true)
  );
  IF v_count <> 3 THEN
    RAISE EXCEPTION 'Expected three approved subscription plans; found %', v_count;
  END IF;

  IF EXISTS (
    SELECT 1
    FROM pg_catalog.pg_class c
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relkind IN ('r','p')
      AND NOT EXISTS (
        SELECT 1
        FROM pg_catalog.pg_depend d
        WHERE d.classid = 'pg_catalog.pg_class'::regclass
          AND d.objid = c.oid
          AND d.deptype = 'e'
      )
      AND NOT c.relrowsecurity
  ) THEN
    RAISE EXCEPTION 'A public table exists without row-level security';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_catalog.pg_event_trigger
    WHERE evtname = 'ensure_rls'
      AND evtenabled <> 'D'
      AND evtfoid = 'public.rls_auto_enable()'::regprocedure
  ) THEN
    RAISE EXCEPTION 'The ensure_rls event trigger is missing or disabled';
  END IF;

  IF position('WHEN OTHERS' IN upper(pg_catalog.pg_get_functiondef('public.rls_auto_enable()'::regprocedure))) > 0 THEN
    RAISE EXCEPTION 'rls_auto_enable still contains a fail-open exception handler';
  END IF;

  IF has_function_privilege('anon', 'public.dsk_current_roles()', 'EXECUTE')
     OR NOT has_function_privilege('authenticated', 'public.dsk_current_roles()', 'EXECUTE') THEN
    RAISE EXCEPTION 'Role facade execute privileges are incorrect';
  END IF;

  IF has_function_privilege('anon', 'public.dsk_moderation_queue()', 'EXECUTE')
     OR NOT has_function_privilege('authenticated', 'public.dsk_moderation_queue()', 'EXECUTE') THEN
    RAISE EXCEPTION 'Moderation queue execute privileges are incorrect';
  END IF;

  IF has_function_privilege('anon', 'public.confirm_payment_manual(uuid,text,bigint,text)', 'EXECUTE')
     OR NOT has_function_privilege('authenticated', 'public.confirm_payment_manual(uuid,text,bigint,text)', 'EXECUTE') THEN
    RAISE EXCEPTION 'Manual payment confirmation execute privileges are incorrect';
  END IF;

  IF has_function_privilege('authenticated', 'public.activate_free_plan()', 'EXECUTE')
     OR has_function_privilege('anon', 'public.activate_free_plan()', 'EXECUTE') THEN
    RAISE EXCEPTION 'Obsolete free-plan activation RPC is still executable';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_catalog.pg_indexes
                 WHERE schemaname='public' AND indexname='media_upload_attempts_user_id_idx')
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_indexes
                    WHERE schemaname='public' AND indexname='payment_provider_events_transaction_id_idx')
     OR NOT EXISTS (SELECT 1 FROM pg_catalog.pg_indexes
                    WHERE schemaname='public' AND indexname='payment_transactions_plan_id_idx') THEN
    RAISE EXCEPTION 'One or more required foreign-key indexes are missing';
  END IF;

  RAISE NOTICE 'DSK Phase 1 database assertions passed';
END;
$phase1_assert$;
