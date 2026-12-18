-- DSK MUZIK PULSE — stockage privé avec lecture des seules œuvres approuvées.
-- Les fichiers non approuvés ne sont pas accessibles publiquement.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'dsk-media',
  'dsk-media',
  false,
  52428800,
  array['audio/mpeg','audio/wav','audio/x-wav','audio/mp4','audio/aac','image/jpeg','image/png','image/webp']
)
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "Public can read DSK media objects" on storage.objects;
drop policy if exists "Read approved DSK media objects" on storage.objects;
create policy "Read approved DSK media objects"
on storage.objects for select to anon, authenticated
using (
  bucket_id = 'dsk-media'
  and (
    exists (
      select 1 from public.media_items mi
      where mi.storage_bucket = 'dsk-media'
        and (mi.storage_path = name or mi.cover_path = name)
        and mi.publication_status = 'approved'
    )
    or exists (
      select 1 from public.media_items mi
      where mi.storage_bucket = 'dsk-media'
        and (mi.storage_path = name or mi.cover_path = name)
        and mi.submitted_by = (select auth.uid())
    )
    or public.has_role('admin')
    or public.has_role('moderator')
  )
);

drop policy if exists "Users upload media into own folder" on storage.objects;
create policy "Users upload media into own folder"
on storage.objects for insert to authenticated
with check (
  bucket_id = 'dsk-media'
  and (storage.foldername(name))[1] = (select auth.uid())::text
);

drop policy if exists "Users update media in own folder" on storage.objects;
create policy "Users update media in own folder"
on storage.objects for update to authenticated
using (
  bucket_id = 'dsk-media'
  and (storage.foldername(name))[1] = (select auth.uid())::text
)
with check (
  bucket_id = 'dsk-media'
  and (storage.foldername(name))[1] = (select auth.uid())::text
);

drop policy if exists "Users delete media in own folder" on storage.objects;
create policy "Users delete media in own folder"
on storage.objects for delete to authenticated
using (
  bucket_id = 'dsk-media'
  and (storage.foldername(name))[1] = (select auth.uid())::text
);


-- Reconstruct the DDL event trigger used by the deployed database.
-- Fail closed: a public table is not accepted if RLS cannot be enabled.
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
