
begin;
create or replace function private.dsk_media_referenced(p_path text)
returns boolean language sql stable security definer set search_path=''
as $$
 select case when p_path is null then false
  when (storage.foldername(p_path))[1] is distinct from (select auth.uid())::text
   and not (private.has_role('admin') or private.has_role('moderator')
    or coalesce(auth.role(),'')='service_role') then false
  else exists(select 1 from public.media_items mi
   where mi.storage_bucket='dsk-media' and (mi.storage_path=p_path or mi.cover_path=p_path))
 end;
$$;
revoke all on function private.dsk_media_referenced(text) from public;
grant execute on function private.dsk_media_referenced(text) to authenticated,service_role;

alter policy "DSK media update" on storage.objects
using(bucket_id='dsk-media' and (storage.foldername(name))[1]=(select auth.uid())::text
 and not private.dsk_media_referenced(name))
with check(bucket_id='dsk-media' and (storage.foldername(name))[1]=(select auth.uid())::text
 and public.dsk_valid_media_path(name,(select auth.uid()),null)
 and not private.dsk_media_referenced(name));
alter policy "DSK media delete" on storage.objects
using(bucket_id='dsk-media' and (storage.foldername(name))[1]=(select auth.uid())::text
 and not private.dsk_media_referenced(name));

revoke all on function public.dsk_media_referenced(text) from public,anon,authenticated;
commit;
