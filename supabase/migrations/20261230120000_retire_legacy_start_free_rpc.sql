begin;

-- START is a paid plan. The Edge Function now routes every paid plan through
-- create_payment_request; retire the obsolete authenticated free-plan RPC.
revoke all on function public.activate_free_plan() from public, anon, authenticated;

commit;
