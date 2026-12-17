begin;

-- Reconstruct the event-trigger guard missing from the checked-in baseline.
-- Fail closed: if RLS cannot be enabled on a new public table, the DDL fails.
create or replace function public.rls_auto_enable()
returns event_trigger
language plpgsql
security definer
set search_path = pg_catalog
as $$
declare
  cmd record;
  tbl name;
begin
  for cmd in
    select *
    from pg_catalog.pg_event_trigger_ddl_commands()
    where command_tag in ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
      and object_type in ('table','partitioned table')
  loop
    if cmd.schema_name = 'public' then
      select c.relname
        into tbl
        from pg_catalog.pg_class c
       where c.oid = cmd.objid;

      if tbl is null then
        raise exception 'Impossible d’identifier la table créée dans public'
          using errcode = 'P0001';
      end if;

      execute format(
        'alter table %I.%I enable row level security',
        cmd.schema_name,
        tbl
      );
      raise log 'rls_auto_enable: enabled RLS on %', cmd.object_identity;
    end if;
  end loop;
end;
$$;

do $$
declare
  existing_function oid;
begin
  select evtfoid
    into existing_function
    from pg_catalog.pg_event_trigger
   where evtname = 'ensure_rls';

  if existing_function is null then
    execute 'create event trigger ensure_rls on ddl_command_end execute function public.rls_auto_enable()';
  elsif existing_function <> 'public.rls_auto_enable()'::regprocedure then
    raise exception 'L’event trigger ensure_rls existe déjà avec une autre fonction'
      using errcode = 'P0001';
  end if;
end;
$$;

commit;
