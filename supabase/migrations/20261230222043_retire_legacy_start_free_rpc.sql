begin;

-- START is a paid plan. The deployed Edge Function now routes every paid
-- plan through create_payment_request; retire the obsolete free-plan RPC.
revoke all on function public.activate_free_plan() from public, anon, authenticated;

commit;
