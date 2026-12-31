begin;

-- Tips are read-only for browser roles until a trusted payment/tip
-- confirmation workflow exists. RLS alone is not a substitute for GRANT.
revoke insert, update, delete, truncate, references, trigger
  on table public.tips from anon, authenticated;

grant select on table public.tips to authenticated;

commit;
