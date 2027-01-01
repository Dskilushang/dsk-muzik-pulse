-- Allow authenticated artists to upload the cover object belonging to
-- their own active upload attempt. The previous policy checked metadata.size
-- during the Storage INSERT, before Storage had persisted that metadata,
-- causing valid cover uploads to fail with an RLS violation.
--
-- The finalization RPC submit_media validates the persisted cover size
-- (maximum 5 MiB) before creating the media_items row. The client then
-- abandons and removes the temporary objects if finalization is rejected.

drop policy if exists "DSK media insert" on storage.objects;

create policy "DSK media insert"
on storage.objects
for insert
to authenticated
with check (
  bucket_id = 'dsk-media'
  and (storage.foldername(name))[1] = (select auth.uid())::text
  and exists (
    select 1
    from public.media_upload_attempts a
    where a.user_id = (select auth.uid())
      and a.status = 'uploading'
      and a.created_at >= now() - interval '2 hours'
      and (
        (a.audio_path = objects.name
          and public.dsk_valid_media_path(objects.name, a.user_id, 'audio'))
        or
        (a.cover_path = objects.name
          and public.dsk_valid_media_path(objects.name, a.user_id, 'cover'))
      )
  )
);
