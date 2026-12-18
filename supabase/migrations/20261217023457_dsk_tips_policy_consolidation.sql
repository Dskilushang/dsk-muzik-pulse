
begin;
drop policy if exists "artist reads own received tips" on public.tips;
drop policy if exists "sender reads own tips" on public.tips;
create policy "participants and finance read tips" on public.tips
for select to authenticated
using (
 sender_user_id=(select auth.uid())
 or exists(select 1 from public.artist_profiles ap
   where ap.id=tips.artist_id and ap.user_id=(select auth.uid()))
 or private.has_role('admin')
 or private.has_role('finance')
);
commit;
