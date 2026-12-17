
begin;
create schema if not exists private;
revoke all on schema private from public;
grant usage on schema private to anon,authenticated,service_role;

create or replace function private.has_role(required_role text)
returns boolean language sql stable security definer set search_path=''
as $$
 select exists(
  select 1 from public.user_roles ur
  where ur.user_id=(select auth.uid()) and ur.role=required_role
 );
$$;
revoke all on function private.has_role(text) from public;
grant execute on function private.has_role(text) to anon,authenticated;

-- Move RLS expressions off the exposed public RPC endpoint without changing policy semantics.
do $$
declare p record; q text; c text;
begin
 for p in
  select schemaname,tablename,policyname,qual,with_check
  from pg_policies
  where schemaname in ('public','storage')
    and (coalesce(qual,'') like '%has_role(%' or coalesce(with_check,'') like '%has_role(%')
 loop
  q:=case when p.qual is null then null else replace(p.qual,'has_role(','private.has_role(') end;
  c:=case when p.with_check is null then null else replace(p.with_check,'has_role(','private.has_role(') end;
  if q is not null and c is not null then
   execute format('alter policy %I on %I.%I using (%s) with check (%s)',p.policyname,p.schemaname,p.tablename,q,c);
  elsif q is not null then
   execute format('alter policy %I on %I.%I using (%s)',p.policyname,p.schemaname,p.tablename,q);
  elsif c is not null then
   execute format('alter policy %I on %I.%I with check (%s)',p.policyname,p.schemaname,p.tablename,c);
  end if;
 end loop;
end $$;

-- Trigger functions run with the invoking user's rights, so route their role check through private.
do $$
declare v text;
begin
 select pg_get_functiondef('public.dsk_guard_media()'::regprocedure) into v;
 v:=replace(v,'public.has_role(','private.has_role(');
 execute v;
end $$;

-- This boolean helper is no longer callable through /rest/v1/rpc.
revoke all on function public.has_role(text) from public,anon,authenticated;
commit;
