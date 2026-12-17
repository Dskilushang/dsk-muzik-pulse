
begin;

-- Column-level grants from the original baseline are explicitly removed too.
do $$
declare r record;
begin
  for r in
    select table_schema, table_name, column_name
    from information_schema.column_privileges
    where table_schema='public'
      and grantee in ('anon','authenticated','PUBLIC')
  loop
    execute format('revoke all privileges (%I) on table %I.%I from public, anon, authenticated',
      r.column_name,r.table_schema,r.table_name);
  end loop;
end $$;

revoke all privileges on all tables in schema public from public, anon, authenticated;
revoke all privileges on all sequences in schema public from public, anon, authenticated;

-- Re-establish only the browser grants required by the existing RLS policies.
grant select on public.artist_profiles, public.media_items, public.subscription_plans to anon;
grant select, insert, update on public.user_profiles, public.artist_profiles,
  public.media_items, public.promotion_campaigns, public.tips to authenticated;
grant select on public.subscription_plans, public.payment_transactions, public.subscriptions
  to authenticated;
revoke all on public.user_roles, public.admin_audit_logs from public, anon, authenticated;
grant select on public.admin_audit_logs to authenticated;

-- has_role() is used by existing anon/authenticated RLS expressions; it returns only a boolean.
-- Keep EXECUTE for policy evaluation, but its body is read-only and has an empty search_path.
revoke all on function public.rls_auto_enable() from public, anon, authenticated;

create or replace function public.dsk_valid_media_path(
  p_path text, p_owner uuid, p_kind text default null
) returns boolean
language sql immutable
set search_path = ''
as $$
  select case
    when p_path is null or p_owner is null then false
    when p_path !~ ('^' || p_owner::text || '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.][a-z0-9]+$') then false
    when p_kind='audio' then lower(substring(p_path from '[.]([^.]+)$')) in ('mp3','wav','m4a','aac')
    when p_kind='cover' then lower(substring(p_path from '[.]([^.]+)$')) in ('jpg','jpeg','png','webp')
    when p_kind is null then lower(substring(p_path from '[.]([^.]+)$')) in ('mp3','wav','m4a','aac','jpg','jpeg','png','webp')
    else false
  end;
$$;
revoke all on function public.dsk_valid_media_path(text,uuid,text) from public, anon;
grant execute on function public.dsk_valid_media_path(text,uuid,text) to authenticated, service_role;

create or replace function public.dsk_media_referenced(p_path text)
returns boolean language sql stable security definer set search_path=''
as $$
  select case when p_path is null then false
    when (storage.foldername(p_path))[1] is distinct from (select auth.uid())::text
      and not (public.has_role('admin') or public.has_role('moderator')
        or coalesce(auth.role(),'')='service_role')
      then false
    else exists (
      select 1 from public.media_items mi
      where mi.storage_bucket='dsk-media' and (mi.storage_path=p_path or mi.cover_path=p_path)
    )
  end;
$$;
revoke all on function public.dsk_media_referenced(text) from public, anon;
grant execute on function public.dsk_media_referenced(text) to authenticated, service_role;

create or replace function public.dsk_safe_http_url(p_url text)
returns boolean language sql immutable set search_path=''
as $$
  select p_url is not null and length(p_url)<=2048
    and p_url ~ '^https?://[^/@[:space:]]+([/:?#][^[:space:]]*)?$';
$$;
revoke all on function public.dsk_safe_http_url(text) from public, anon;
grant execute on function public.dsk_safe_http_url(text) to authenticated, service_role;

create or replace function public.dsk_guard_media()
returns trigger language plpgsql set search_path=''
as $$
declare
  v_paths_changed boolean := tg_op='INSERT';
  v_urls_changed boolean := tg_op='INSERT';
begin
  if tg_op='UPDATE' then
    v_paths_changed := new.storage_bucket is distinct from old.storage_bucket
      or new.storage_path is distinct from old.storage_path
      or new.cover_path is distinct from old.cover_path
      or new.submitted_by is distinct from old.submitted_by;
    v_urls_changed := new.audio_url is distinct from old.audio_url
      or new.cover_url is distinct from old.cover_url;
  end if;

  if v_paths_changed and new.storage_bucket is not null and new.storage_bucket <> 'dsk-media' then
    raise exception 'Bucket média non autorisé' using errcode='23514';
  end if;
  if v_paths_changed and new.storage_bucket is null
    and (new.storage_path is not null or new.cover_path is not null) then
    raise exception 'Chemin Storage sans bucket' using errcode='23514';
  end if;
  if v_paths_changed and new.storage_bucket='dsk-media' then
    if not public.dsk_valid_media_path(new.storage_path,new.submitted_by,'audio') then
      raise exception 'Chemin audio invalide ou étranger' using errcode='23514';
    end if;
    if new.cover_path is not null
      and not public.dsk_valid_media_path(new.cover_path,new.submitted_by,'cover') then
      raise exception 'Chemin couverture invalide ou étrangère' using errcode='23514';
    end if;
    if new.cover_path is not null and new.cover_path=new.storage_path then
      raise exception 'Audio et couverture doivent être distincts' using errcode='23514';
    end if;
  end if;
  if (tg_op='INSERT' or new.publication_status='approved')
    and new.storage_path is null and not public.dsk_safe_http_url(new.audio_url) then
    raise exception 'Une source audio valide est requise' using errcode='23514';
  end if;
  if v_urls_changed and new.audio_url is not null and not public.dsk_safe_http_url(new.audio_url) then
    raise exception 'URL audio invalide' using errcode='23514';
  end if;
  if v_urls_changed and new.cover_url is not null and not public.dsk_safe_http_url(new.cover_url) then
    raise exception 'URL couverture invalide' using errcode='23514';
  end if;
  if tg_op='UPDATE' then
    if old.publication_status='approved' and (
      new.storage_bucket is distinct from old.storage_bucket
      or new.storage_path is distinct from old.storage_path
      or new.cover_path is distinct from old.cover_path
    ) then
      raise exception 'Les chemins approuvés sont immuables' using errcode='23514';
    end if;
    if (new.artist_id is distinct from old.artist_id or new.submitted_by is distinct from old.submitted_by)
      and not public.has_role('admin') then
      raise exception 'Provenance de l’œuvre protégée' using errcode='42501';
    end if;
  end if;
  if new.publication_status='approved' then
    if tg_op='INSERT' or old.publication_status is distinct from 'approved' then
      new.published_at:=now();
    elsif old.published_at is not null then
      new.published_at:=old.published_at;
    else
      new.published_at:=now();
    end if;
  else
    new.published_at:=null;
  end if;
  return new;
end;
$$;
drop trigger if exists dsk_guard_media on public.media_items;
create trigger dsk_guard_media before insert or update on public.media_items
for each row execute function public.dsk_guard_media();

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values ('dsk-media','dsk-media',false,52428800,
  array['audio/mpeg','audio/wav','audio/x-wav','audio/mp4','audio/aac','image/jpeg','image/png','image/webp'])
on conflict(id) do update set public=false,file_size_limit=excluded.file_size_limit,
  allowed_mime_types=excluded.allowed_mime_types;

drop policy if exists "Public can read DSK media objects" on storage.objects;
drop policy if exists "Read approved DSK media objects" on storage.objects;
drop policy if exists "Users upload media into own folder" on storage.objects;
drop policy if exists "Users update media in own folder" on storage.objects;
drop policy if exists "Users delete media in own folder" on storage.objects;
drop policy if exists "DSK media read" on storage.objects;
drop policy if exists "DSK media insert" on storage.objects;
drop policy if exists "DSK media update" on storage.objects;
drop policy if exists "DSK media delete" on storage.objects;

create policy "DSK media read" on storage.objects for select to anon, authenticated
using (bucket_id='dsk-media' and (
  exists (
    select 1 from public.media_items mi
    join public.artist_profiles ap on ap.id=mi.artist_id
    where mi.storage_bucket='dsk-media'
      and (mi.storage_path=name or mi.cover_path=name)
      and mi.publication_status='approved' and ap.publication_status='published'
  )
  or (storage.foldername(name))[1]=(select auth.uid())::text
  or exists (
    select 1 from public.media_items mi
    where mi.storage_bucket='dsk-media' and (mi.storage_path=name or mi.cover_path=name)
      and (mi.submitted_by=(select auth.uid()) or public.has_role('admin') or public.has_role('moderator'))
  )
));

create policy "DSK media update" on storage.objects for update to authenticated
using (bucket_id='dsk-media'
  and (storage.foldername(name))[1]=(select auth.uid())::text
  and not public.dsk_media_referenced(name))
with check (bucket_id='dsk-media'
  and (storage.foldername(name))[1]=(select auth.uid())::text
  and public.dsk_valid_media_path(name,(select auth.uid()),null)
  and not public.dsk_media_referenced(name));

create policy "DSK media delete" on storage.objects for delete to authenticated
using (bucket_id='dsk-media'
  and (storage.foldername(name))[1]=(select auth.uid())::text
  and not public.dsk_media_referenced(name));

create or replace function public.dsk_protect_storage_delete()
returns trigger language plpgsql security definer set search_path=''
as $$
begin
  if old.bucket_id='dsk-media' and exists (
    select 1 from public.media_items mi where mi.storage_bucket='dsk-media'
      and (mi.storage_path=old.name or mi.cover_path=old.name)
  ) then
    raise exception 'Objet référencé : suppression interdite' using errcode='23514';
  end if;
  return old;
end;
$$;
revoke all on function public.dsk_protect_storage_delete() from public, anon, authenticated, service_role;
drop trigger if exists dsk_protect_storage_delete on storage.objects;
create trigger dsk_protect_storage_delete before delete on storage.objects
for each row execute function public.dsk_protect_storage_delete();

create or replace function public.dsk_audit_fields(p_table text,p_row jsonb)
returns jsonb language sql immutable set search_path=''
as $$
select case when p_row is null then null::jsonb else case p_table
  when 'artist_profiles' then jsonb_build_object('publication_status',p_row->>'publication_status','user_id',p_row->>'user_id')
  when 'media_items' then jsonb_build_object('publication_status',p_row->>'publication_status',
    'published_at',p_row->>'published_at','artist_id',p_row->>'artist_id','submitted_by',p_row->>'submitted_by',
    'storage_bucket',p_row->>'storage_bucket','storage_path',p_row->>'storage_path','cover_path',p_row->>'cover_path')
  when 'payment_transactions' then jsonb_build_object('status',p_row->>'status','plan_code',p_row->>'plan_code',
    'amount_minor',p_row->>'amount_minor','currency_code',p_row->>'currency_code','provider',p_row->>'provider',
    'provider_reference',p_row->>'provider_reference','request_key',p_row->>'request_key',
    'subscription_id',p_row->>'subscription_id','confirmed_at',p_row->>'confirmed_at')
  when 'subscriptions' then jsonb_build_object('status',p_row->>'status','plan_id',p_row->>'plan_id',
    'starts_at',p_row->>'starts_at','ends_at',p_row->>'ends_at')
  else '{}'::jsonb end end;
$$;
revoke all on function public.dsk_audit_fields(text,jsonb) from public, anon, authenticated;

create or replace function public.dsk_audit_change()
returns trigger language plpgsql security definer set search_path=''
as $$
declare
  previous_row jsonb := case when tg_op='INSERT' then null else to_jsonb(old) end;
  next_row jsonb := case when tg_op='DELETE' then null else to_jsonb(new) end;
  changed text[] := array[]::text[];
  k text; v jsonb;
begin
  if tg_op='UPDATE' then
    for k,v in select * from jsonb_each(coalesce(next_row,'{}'::jsonb)) loop
      if k not in ('updated_at') and (previous_row->k) is distinct from v then
        changed:=array_append(changed,k);
      end if;
    end loop;
    if cardinality(changed)=0 then return new; end if;
  end if;
  insert into public.admin_audit_logs(actor_user_id,action,target_table,target_id,details)
  values ((select auth.uid()),tg_table_name||'.'||lower(tg_op),tg_table_name,
    coalesce(next_row->>'id',previous_row->>'id'),
    jsonb_build_object('before',public.dsk_audit_fields(tg_table_name,previous_row),
      'after',public.dsk_audit_fields(tg_table_name,next_row),'changed_fields',changed,
      'actor_role',coalesce(auth.role(),'unknown'),
      'reason',nullif(current_setting('dsk.audit_reason',true),''),
      'provider_event_id',nullif(current_setting('dsk.payment_event_id',true),'')));
  if tg_op='DELETE' then return old; end if;
  return new;
end;
$$;
revoke all on function public.dsk_audit_change() from public, anon, authenticated;

drop trigger if exists dsk_audit_artist on public.artist_profiles;
create trigger dsk_audit_artist after insert or update or delete on public.artist_profiles
for each row execute function public.dsk_audit_change();
drop trigger if exists dsk_audit_media on public.media_items;
create trigger dsk_audit_media after insert or update or delete on public.media_items
for each row execute function public.dsk_audit_change();
drop trigger if exists dsk_audit_payment on public.payment_transactions;
create trigger dsk_audit_payment after insert or update or delete on public.payment_transactions
for each row execute function public.dsk_audit_change();
drop trigger if exists dsk_audit_subscription on public.subscriptions;
create trigger dsk_audit_subscription after insert or update or delete on public.subscriptions
for each row execute function public.dsk_audit_change();

drop policy if exists "DSK admin reads audit" on public.admin_audit_logs;
create policy "DSK admin reads audit" on public.admin_audit_logs for select to authenticated
using (public.has_role('admin') or (public.has_role('finance') and target_table in ('payment_transactions','subscriptions')));

create or replace function public.dsk_moderate_artist(p_id uuid,p_status text,p_reason text default null)
returns void language plpgsql security definer set search_path=''
as $$
begin
  if auth.uid() is null or not public.has_role('admin') then
    raise exception 'Admin requis' using errcode='42501';
  end if;
  if p_status is null or p_status not in ('published','rejected','suspended') then
    raise exception 'Statut invalide' using errcode='22023';
  end if;
  if p_status in ('rejected','suspended') and nullif(trim(coalesce(p_reason,'')),'') is null then
    raise exception 'Motif requis' using errcode='22023';
  end if;
  perform set_config('dsk.audit_reason',left(coalesce(p_reason,''),500),true);
  update public.artist_profiles set publication_status=p_status where id=p_id;
  if not found then raise exception 'Artiste introuvable' using errcode='P0002'; end if;
end;
$$;
revoke all on function public.dsk_moderate_artist(uuid,text,text) from public, anon;
grant execute on function public.dsk_moderate_artist(uuid,text,text) to authenticated;

create or replace function public.dsk_moderate_media(p_id uuid,p_status text,p_reason text default null)
returns void language plpgsql security definer set search_path=''
as $$
begin
  if auth.uid() is null or not (public.has_role('admin') or public.has_role('moderator')) then
    raise exception 'Modération requise' using errcode='42501';
  end if;
  if p_status is null or p_status not in ('approved','rejected','suspended') then
    raise exception 'Statut invalide' using errcode='22023';
  end if;
  if p_status in ('rejected','suspended') and nullif(trim(coalesce(p_reason,'')),'') is null then
    raise exception 'Motif requis' using errcode='22023';
  end if;
  perform set_config('dsk.audit_reason',left(coalesce(p_reason,''),500),true);
  update public.media_items set publication_status=p_status where id=p_id;
  if not found then raise exception 'Œuvre introuvable' using errcode='P0002'; end if;
end;
$$;
revoke all on function public.dsk_moderate_media(uuid,text,text) from public, anon;
grant execute on function public.dsk_moderate_media(uuid,text,text) to authenticated;

create index if not exists dsk_media_catalog_page_idx on public.media_items(published_at desc nulls last,id desc) where publication_status='approved';
create index if not exists dsk_media_artist_page_idx on public.media_items(artist_id,published_at desc nulls last,id desc) where publication_status='approved';
create index if not exists dsk_media_created_page_idx on public.media_items(created_at desc,id desc);
create index if not exists dsk_media_audio_ref_idx on public.media_items(storage_bucket,storage_path) where storage_path is not null;
create index if not exists dsk_media_cover_ref_idx on public.media_items(storage_bucket,cover_path) where cover_path is not null;
create index if not exists dsk_audit_page_idx on public.admin_audit_logs(created_at desc,id desc);
create index if not exists dsk_payment_user_page_idx on public.payment_transactions(user_id,created_at desc,id desc);

commit;
