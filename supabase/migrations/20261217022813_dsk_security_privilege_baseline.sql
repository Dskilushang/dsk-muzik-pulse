
begin;

-- Remove browser privileges that bypass RLS or are not part of the application access model.
revoke delete, truncate, references, trigger
on all tables in schema public
from public, anon, authenticated;

-- These two tables must not be writable/readable directly by browser roles.
revoke all on table public.user_roles, public.admin_audit_logs
from public, anon, authenticated;

-- Identity/serial sequences are server-side implementation details.
revoke all on all sequences in schema public
from public, anon, authenticated;

-- This function is a DDL trigger implementation, not a browser RPC endpoint.
revoke execute on function public.rls_auto_enable()
from public, anon, authenticated;

commit;
