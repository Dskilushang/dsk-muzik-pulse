begin;

-- Public, read-only role facade for browser clients.
-- The underlying user_roles table remains inaccessible to browser roles.
create or replace function public.dsk_current_roles()
returns text[]
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    array_agg(ur.role order by ur.role),
    array[]::text[]
  )
  from public.user_roles ur
  where ur.user_id = (select auth.uid());
$$;

revoke all on function public.dsk_current_roles() from public, anon;
grant execute on function public.dsk_current_roles() to authenticated;

-- Trigger functions execute with the caller's privileges. Use the private
-- SECURITY DEFINER helper rather than the revoked public.has_role RPC.
create or replace function public.prevent_artist_status_escalation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if old.user_id = (select auth.uid())
     and new.publication_status is distinct from old.publication_status
     and not private.has_role('admin') then
    raise exception 'Only an administrator can change artist publication status'
      using errcode = '42501';
  end if;
  return new;
end;
$$;

commit;
