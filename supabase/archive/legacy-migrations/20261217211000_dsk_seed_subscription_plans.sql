-- ARCHIVED: superseded migration; intentionally excluded from Supabase CLI replay.
-- The effective implementation is in later migrations under supabase/migrations/.
-- Kept here for historical review only. Do not execute manually.

begin;

-- Initial paid subscription catalogue. Prices are stored in centimes (x100).
-- Existing rows are never overwritten by this bootstrap migration.
insert into public.subscription_plans
  (code, name, price_minor, currency_code, billing_period, is_active, features)
values
  ('start', 'START', 250000, 'AOA', 'monthly', true, '{}'::jsonb),
  ('viral', 'VIRAL', 1500000, 'AOA', 'monthly', true, '{}'::jsonb),
  ('lenda', 'LENDA', 2500000, 'AOA', 'monthly', true, '{}'::jsonb)
on conflict (code) do nothing;

-- Fail closed if a code already exists with a different price or billing model.
do $$
begin
  if exists (
    select 1
    from (values
      ('start', 250000::bigint),
      ('viral', 1500000::bigint),
      ('lenda', 2500000::bigint)
    ) as expected(code, price_minor)
    join public.subscription_plans actual using (code)
    where actual.price_minor <> expected.price_minor
       or actual.currency_code <> 'AOA'
       or actual.billing_period <> 'monthly'
       or actual.is_active is not true
  ) then
    raise exception 'Catalogue DSK : un plan existant ne correspond pas aux tarifs validés'
      using errcode = '23514';
  end if;
end;
$$;

commit;
