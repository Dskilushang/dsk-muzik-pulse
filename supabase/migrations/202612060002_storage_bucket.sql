-- DSK MUZIK PULSE — Supabase Storage
-- Bucket public pour la lecture des œuvres approuvées.
-- Les téléversements sont isolés dans le dossier correspondant à l'UID Auth.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'dsk-media',
  'dsk-media',
  true,
  52428800,
  array['audio/mpeg','audio/wav','audio/x-wav','audio/mp4','audio/aac','image/jpeg','image/png','image/webp']
)
on conflict (id) do update
set public = excluded.public,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "Public can read DSK media objects" on storage.objects;
create policy "Public can read DSK media objects"
on storage.objects for select to anon, authenticated
using (bucket_id = 'dsk-media');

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
