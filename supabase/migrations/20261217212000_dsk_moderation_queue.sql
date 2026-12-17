begin;

-- Moderators may review media items without broadening SELECT access to
-- unpublished artist_profiles. Return only the fields needed by the queue.
create or replace function public.dsk_moderation_queue()
returns table (
  id uuid,
  title text,
  genre text,
  publication_status text,
  audio_url text,
  cover_url text,
  storage_bucket text,
  storage_path text,
  cover_path text,
  artist_name text,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or not (private.has_role('admin') or private.has_role('moderator')) then
    raise exception 'Modération requise' using errcode = '42501';
  end if;

  return query
    select mi.id, mi.title, mi.genre, mi.publication_status,
           mi.audio_url, mi.cover_url, mi.storage_bucket,
           mi.storage_path, mi.cover_path, ap.artist_name, mi.created_at
    from public.media_items mi
    join public.artist_profiles ap on ap.id = mi.artist_id
    order by mi.created_at desc;
end;
$$;

revoke all on function public.dsk_moderation_queue() from public, anon;
grant execute on function public.dsk_moderation_queue() to authenticated;

commit;
