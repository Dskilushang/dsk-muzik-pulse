
begin;
revoke all privileges on public.payment_transactions,public.subscriptions from public,anon,authenticated;
grant select on public.payment_transactions,public.subscriptions to authenticated;
drop policy if exists "user submits pending payment request" on public.payment_transactions;
drop policy if exists "user reads own transactions" on public.payment_transactions;
create policy "user reads own transactions" on public.payment_transactions for select to authenticated
using(user_id=(select auth.uid()) or public.has_role('admin') or public.has_role('finance'));
alter table public.payment_transactions add column if not exists request_key uuid;
alter table public.payment_transactions add column if not exists plan_id uuid references public.subscription_plans(id) on delete restrict;
create unique index if not exists dsk_payment_user_request_key_idx on public.payment_transactions(user_id,request_key) where request_key is not null;
create unique index if not exists dsk_subscription_one_active_idx on public.subscriptions(user_id) where status='active';

create table if not exists public.payment_provider_events(
 provider text not null,event_id text not null,
 transaction_id uuid not null references public.payment_transactions(id) on delete restrict,
 payload_hash text not null check(payload_hash ~ '^[0-9a-f]{64}$'),
 received_at timestamptz not null default now(),primary key(provider,event_id));
alter table public.payment_provider_events enable row level security;
revoke all on public.payment_provider_events from public,anon,authenticated;

create table if not exists public.media_upload_attempts(
 id uuid primary key,user_id uuid not null references auth.users(id) on delete cascade,
 audio_path text not null unique,cover_path text unique,
 status text not null default 'uploading' check(status in
 ('uploading','committed','abandoned','cleaning','cleanup_failed','cleaned','referenced')),
 created_at timestamptz not null default now(),updated_at timestamptz not null default now(),
 last_error text,check(cover_path is null or cover_path<>audio_path));
alter table public.media_upload_attempts enable row level security;
revoke all on public.media_upload_attempts from public,anon,authenticated;
grant select on public.media_upload_attempts to authenticated;
drop policy if exists "DSK owner reads upload attempt" on public.media_upload_attempts;
create policy "DSK owner reads upload attempt" on public.media_upload_attempts for select to authenticated
using(user_id=(select auth.uid()));
create index if not exists dsk_upload_cleanup_idx on public.media_upload_attempts(status,created_at,updated_at);

drop policy if exists "DSK media insert" on storage.objects;
create policy "DSK media insert" on storage.objects for insert to authenticated
with check(bucket_id='dsk-media' and (storage.foldername(name))[1]=(select auth.uid())::text
 and exists(select 1 from public.media_upload_attempts a
  where a.user_id=(select auth.uid()) and a.status='uploading'
   and a.created_at>=now()-interval '2 hours'
   and ((a.audio_path=name and public.dsk_valid_media_path(name,a.user_id,'audio'))
    or (a.cover_path=name and public.dsk_valid_media_path(name,a.user_id,'cover')
      and case when coalesce(metadata->>'size','') ~ '^[0-9]+$'
        then (metadata->>'size')::bigint<=5242880 else false end))));

create or replace function public.dsk_require_service()
returns void language plpgsql set search_path=''
as $$ begin
 if coalesce(auth.role(),current_setting('request.jwt.claim.role',true),'')<>'service_role'
  and current_user<>'service_role' then
  raise exception 'Service réservé au serveur' using errcode='42501';
 end if;
end $$;
revoke all on function public.dsk_require_service() from public,anon,authenticated,service_role;

create or replace function public.ensure_artist_profiles(p_display_name text default null)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_email text; v_meta text; v_name text; v_slug text; v_id uuid;
begin
 if v_user is null then raise exception 'Authentification requise' using errcode='42501'; end if;
 select email,raw_user_meta_data->>'display_name' into v_email,v_meta from auth.users where id=v_user;
 v_name:=left(coalesce(nullif(trim(p_display_name),''),nullif(trim(v_meta),''),
  nullif(split_part(v_email,'@',1),''),'Artiste'),120);
 if v_name is null then v_name:='Artiste'; end if;
 insert into public.user_profiles(user_id,display_name,email,preferred_language)
 values(v_user,v_name,v_email,'fr')
 on conflict(user_id) do update set email=excluded.email,
 display_name=coalesce(public.user_profiles.display_name,excluded.display_name);
 select id into v_id from public.artist_profiles where user_id=v_user;
 if v_id is not null then return v_id; end if;
 v_slug:=trim(both '-' from regexp_replace(lower(v_name),'[^a-z0-9]+','-','g'));
 if v_slug='' then v_slug:='artiste'; end if;
 v_slug:=left(v_slug,60)||'-'||left(v_user::text,8);
 insert into public.artist_profiles(user_id,artist_name,slug,publication_status)
 values(v_user,v_name,v_slug,'pending') on conflict(user_id) do nothing returning id into v_id;
 if v_id is null then select id into v_id from public.artist_profiles where user_id=v_user; end if;
 return v_id;
end $$;
revoke all on function public.ensure_artist_profiles(text) from public,anon;
grant execute on function public.ensure_artist_profiles(text) to authenticated;

create or replace function public.register_media_upload(p_id uuid,p_audio_path text,p_cover_path text default null)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v public.media_upload_attempts;
begin
 if v_user is null then raise exception 'Authentification requise' using errcode='42501'; end if;
 if p_id is null or not public.dsk_valid_media_path(p_audio_path,v_user,'audio')
  or (p_cover_path is not null and not public.dsk_valid_media_path(p_cover_path,v_user,'cover'))
  or p_audio_path=p_cover_path then raise exception 'Chemins invalides' using errcode='22023'; end if;
 insert into public.media_upload_attempts(id,user_id,audio_path,cover_path)
 values(p_id,v_user,p_audio_path,p_cover_path) on conflict(id) do nothing;
 select * into v from public.media_upload_attempts where id=p_id for update;
 if v.user_id is distinct from v_user or v.audio_path is distinct from p_audio_path
  or v.cover_path is distinct from p_cover_path then raise exception 'Tentative incompatible' using errcode='23505'; end if;
 if v.status not in ('uploading','committed') then raise exception 'Tentative terminée' using errcode='23505'; end if;
 if v.status='uploading' and v.created_at<now()-interval '2 hours' then raise exception 'Tentative expirée' using errcode='22023'; end if;
 return v.id;
end $$;
revoke all on function public.register_media_upload(uuid,text,text) from public,anon;
grant execute on function public.register_media_upload(uuid,text,text) to authenticated;

create or replace function public.submit_media(p_attempt uuid,p_title text,p_genre text,p_audio_url text default null,p_cover_url text default null)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_artist uuid; v public.media_upload_attempts; v_id uuid;
 v_audio text; v_cover text; v_bucket text;
begin
 if v_user is null then raise exception 'Authentification requise' using errcode='42501'; end if;
 select id into v_artist from public.artist_profiles where user_id=v_user;
 if v_artist is null then raise exception 'Profil artiste requis' using errcode='P0002'; end if;
 if nullif(trim(coalesce(p_title,'')),'') is null or length(p_title)>160 then
  raise exception 'Titre invalide' using errcode='22023'; end if;
 if p_genre is null or p_genre not in ('Kizomba','Kuduro','Semba','Afro House','Rap','Gospel','Trap','R&B') then
  raise exception 'Genre invalide' using errcode='22023'; end if;
 if p_attempt is not null then
  select * into v from public.media_upload_attempts where id=p_attempt and user_id=v_user for update;
  if not found then raise exception 'Tentative introuvable' using errcode='P0002'; end if;
  if v.status='committed' then
   select id into v_id from public.media_items where id=p_attempt and submitted_by=v_user
    and storage_path=v.audio_path and title=trim(p_title) and genre=p_genre;
   if v_id is null then raise exception 'Tentative incohérente' using errcode='23505'; end if;
   return v_id;
  end if;
  if v.status<>'uploading' or v.created_at<now()-interval '2 hours' then
   raise exception 'Tentative expirée' using errcode='22023'; end if;
  if p_audio_url is not null or p_cover_url is not null then
   raise exception 'Ne pas mélanger upload et URL' using errcode='22023'; end if;
  v_id:=p_attempt; v_audio:=v.audio_path; v_cover:=v.cover_path; v_bucket:='dsk-media';
  if not exists(select 1 from storage.objects where bucket_id='dsk-media' and name=v_audio) then
   raise exception 'Fichier audio absent du Storage' using errcode='22023'; end if;
  if v_cover is not null and not exists(select 1 from storage.objects where bucket_id='dsk-media' and name=v_cover) then
   raise exception 'Couverture absente du Storage' using errcode='22023'; end if;
  if v_cover is not null and exists(select 1 from storage.objects where bucket_id='dsk-media'
   and name=v_cover and case when coalesce(metadata->>'size','') ~ '^[0-9]+$'
    then (metadata->>'size')::bigint>5242880 else true end) then
   raise exception 'Couverture supérieure à 5 Mio ou métadonnées invalides' using errcode='22023'; end if;
 else
  if not public.dsk_safe_http_url(p_audio_url)
   or (p_cover_url is not null and not public.dsk_safe_http_url(p_cover_url)) then
   raise exception 'URL invalide' using errcode='22023'; end if;
  v_id:=gen_random_uuid();
 end if;
 insert into public.media_items(id,artist_id,submitted_by,title,genre,media_type,storage_bucket,storage_path,
  cover_path,audio_url,cover_url,publication_status)
 values(v_id,v_artist,v_user,trim(p_title),p_genre,'audio',v_bucket,v_audio,v_cover,p_audio_url,p_cover_url,'pending');
 if p_attempt is not null then update public.media_upload_attempts set status='committed',updated_at=now() where id=p_attempt; end if;
 return v_id;
end $$;
revoke all on function public.submit_media(uuid,text,text,text,text) from public,anon;
grant execute on function public.submit_media(uuid,text,text,text,text) to authenticated;

create or replace function public.abandon_media_upload(p_attempt uuid)
returns boolean language plpgsql security definer set search_path=''
as $$
declare v public.media_upload_attempts; v_user uuid:=auth.uid();
begin
 if v_user is null then raise exception 'Authentification requise' using errcode='42501'; end if;
 select * into v from public.media_upload_attempts where id=p_attempt and user_id=v_user for update;
 if not found then raise exception 'Tentative introuvable' using errcode='P0002'; end if;
 if v.status='committed' or exists(select 1 from public.media_items mi where mi.id=p_attempt
  or (mi.storage_bucket='dsk-media' and (mi.storage_path in (v.audio_path,v.cover_path)
   or mi.cover_path in (v.audio_path,v.cover_path)))) then return false; end if;
 if v.status='uploading' then update public.media_upload_attempts set status='abandoned',updated_at=now() where id=p_attempt; end if;
 return v.status in ('uploading','abandoned');
end $$;
revoke all on function public.abandon_media_upload(uuid) from public,anon;
grant execute on function public.abandon_media_upload(uuid) to authenticated;

create or replace function public.claim_media_cleanup(p_limit integer default 100)
returns table(id uuid,user_id uuid,audio_path text,cover_path text)
language plpgsql security definer set search_path=''
as $$
begin
 perform public.dsk_require_service();
 if p_limit is null or p_limit<1 or p_limit>100 then raise exception 'Limite invalide' using errcode='22023'; end if;
 update public.media_upload_attempts a set status='referenced',updated_at=now()
 where a.status in ('uploading','abandoned','cleanup_failed','cleaning') and exists(
  select 1 from public.media_items mi where mi.id=a.id or (mi.storage_bucket='dsk-media'
   and (mi.storage_path in (a.audio_path,a.cover_path) or mi.cover_path in (a.audio_path,a.cover_path))));
 return query with candidates as(
  select a.id from public.media_upload_attempts a where
   ((a.status='uploading' and a.created_at<now()-interval '2 hours')
    or (a.status in ('abandoned','cleanup_failed') and a.updated_at<now()-interval '15 minutes')
    or (a.status='cleaning' and a.updated_at<now()-interval '30 minutes'))
   and not exists(select 1 from public.media_items mi where mi.id=a.id or (mi.storage_bucket='dsk-media'
    and (mi.storage_path in (a.audio_path,a.cover_path) or mi.cover_path in (a.audio_path,a.cover_path))))
  order by a.created_at limit p_limit for update of a skip locked)
 update public.media_upload_attempts a set status='cleaning',updated_at=now()
 from candidates c where a.id=c.id returning a.id,a.user_id,a.audio_path,a.cover_path;
end $$;
revoke all on function public.claim_media_cleanup(integer) from public,anon,authenticated;
grant execute on function public.claim_media_cleanup(integer) to service_role;

create or replace function public.finish_media_cleanup(p_attempt uuid,p_success boolean,p_error text default null)
returns void language plpgsql security definer set search_path=''
as $$
begin
 perform public.dsk_require_service();
 if exists(select 1 from public.media_upload_attempts a where a.id=p_attempt and exists(
  select 1 from public.media_items mi where mi.id=p_attempt or (mi.storage_bucket='dsk-media'
   and (mi.storage_path in (a.audio_path,a.cover_path) or mi.cover_path in (a.audio_path,a.cover_path)))))
 then
  update public.media_upload_attempts set status='referenced',updated_at=now(),last_error=null where id=p_attempt;
  return;
 end if;
 update public.media_upload_attempts set status=case when p_success then 'cleaned' else 'cleanup_failed' end,
  updated_at=now(),last_error=case when p_success then null else left(coalesce(p_error,''),200) end
 where id=p_attempt and status='cleaning';
end $$;
revoke all on function public.finish_media_cleanup(uuid,boolean,text) from public,anon,authenticated;
grant execute on function public.finish_media_cleanup(uuid,boolean,text) to service_role;

create or replace function public.create_payment_request(p_plan_code text,p_provider text,p_request_key uuid)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_plan public.subscription_plans; v_payment public.payment_transactions;
begin
 if v_user is null then raise exception 'Authentification requise' using errcode='42501'; end if;
 if p_request_key is null or p_plan_code is null or p_plan_code !~ '^[a-z0-9_-]{1,32}$' then raise exception 'Clé ou plan invalide' using errcode='22023'; end if;
 if p_provider is null or p_provider not in ('unitel_money','afrimoney','bank_transfer') then raise exception 'Méthode invalide' using errcode='22023'; end if;
 select * into v_plan from public.subscription_plans where code=p_plan_code and is_active=true;
 if not found or v_plan.price_minor<=0 or v_plan.currency_code is distinct from 'AOA' then raise exception 'Plan payant indisponible' using errcode='22023'; end if;
 perform pg_advisory_xact_lock(hashtextextended(v_user::text||':'||p_request_key::text,0));
 select * into v_payment from public.payment_transactions where user_id=v_user and request_key=p_request_key;
 if found then
  if v_payment.plan_code is distinct from v_plan.code or v_payment.provider is distinct from p_provider then raise exception 'Clé déjà utilisée pour une autre demande' using errcode='23505'; end if;
  return jsonb_build_object('id',v_payment.id,'status',v_payment.status,'plan_code',v_payment.plan_code,
   'amount_minor',v_payment.amount_minor,'currency_code',v_payment.currency_code,'provider',v_payment.provider);
 end if;
 insert into public.payment_transactions(user_id,plan_id,plan_code,amount_minor,currency_code,provider,status,request_key)
 values(v_user,v_plan.id,v_plan.code,v_plan.price_minor,v_plan.currency_code,p_provider,'pending',p_request_key) returning * into v_payment;
 return jsonb_build_object('id',v_payment.id,'status',v_payment.status,'plan_code',v_payment.plan_code,
  'amount_minor',v_payment.amount_minor,'currency_code',v_payment.currency_code,'provider',v_payment.provider);
end $$;
revoke all on function public.create_payment_request(text,text,uuid) from public,anon;
grant execute on function public.create_payment_request(text,text,uuid) to authenticated;

create or replace function public.dsk_activate_subscription(p_user uuid,p_plan uuid)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_plan public.subscription_plans; v_active public.subscriptions; v_id uuid;
begin
 if p_user is null or p_plan is null then raise exception 'Utilisateur/plan requis' using errcode='22023'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_user::text,0));
 select * into v_plan from public.subscription_plans where id=p_plan and is_active=true;
 if not found then raise exception 'Plan indisponible' using errcode='22023'; end if;
 select * into v_active from public.subscriptions where user_id=p_user and status='active'
  order by created_at desc limit 1 for update;
 if found then
  if v_active.plan_id=p_plan then
   if v_plan.price_minor=0 or v_plan.billing_period='one_time' then return v_active.id; end if;
   update public.subscriptions set ends_at=coalesce(greatest(v_active.ends_at,now()),now())
    +case when v_plan.billing_period='yearly' then interval '1 year' else interval '1 month' end,
    updated_at=now() where id=v_active.id;
   return v_active.id;
  end if;
  if v_plan.price_minor=0 then return v_active.id; end if;
  if exists(select 1 from public.subscription_plans sp where sp.id=v_active.plan_id and sp.price_minor>0) then
   raise exception 'Changement de plan payant : arbitrage finance requis' using errcode='23505'; end if;
  update public.subscriptions set status='cancelled',updated_at=now() where id=v_active.id;
 end if;
 insert into public.subscriptions(user_id,plan_id,status,starts_at,ends_at)
 values(p_user,p_plan,'active',now(),case when v_plan.price_minor=0 then null
  when v_plan.billing_period='monthly' then now()+interval '1 month'
  when v_plan.billing_period='yearly' then now()+interval '1 year' else null end)
 returning id into v_id;
 return v_id;
end $$;
revoke all on function public.dsk_activate_subscription(uuid,uuid) from public,anon,authenticated,service_role;

create or replace function public.activate_free_plan()
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_user uuid:=auth.uid(); v_plan uuid; v_subscription uuid; v_code text;
begin
 if v_user is null then raise exception 'Authentification requise' using errcode='42501'; end if;
 select id into v_plan from public.subscription_plans where code='start' and is_active=true and price_minor=0;
 if v_plan is null then raise exception 'Plan gratuit indisponible' using errcode='22023'; end if;
 v_subscription:=public.dsk_activate_subscription(v_user,v_plan);
 select sp.code into v_code from public.subscriptions s join public.subscription_plans sp on sp.id=s.plan_id where s.id=v_subscription;
 return jsonb_build_object('subscription_id',v_subscription,'plan_code',v_code);
end $$;
revoke all on function public.activate_free_plan() from public,anon;
grant execute on function public.activate_free_plan() to authenticated;

create or replace function public.confirm_payment_manual(p_payment uuid,p_reference text,p_amount bigint,p_currency text)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v public.payment_transactions; v_subscription uuid;
begin
 if auth.uid() is null or not(public.has_role('admin') or public.has_role('finance')) then raise exception 'Finance/admin requis' using errcode='42501'; end if;
 if nullif(trim(coalesce(p_reference,'')),'') is null or length(p_reference)>200 then raise exception 'Référence obligatoire' using errcode='22023'; end if;
 if p_amount is null or p_amount<=0 or p_currency is distinct from 'AOA' then raise exception 'Montant/devise invalides' using errcode='22023'; end if;
 p_reference:=trim(p_reference);
 select * into v from public.payment_transactions where id=p_payment for update;
 if not found then raise exception 'Paiement introuvable' using errcode='P0002'; end if;
 if v.amount_minor<>p_amount or v.currency_code<>p_currency then raise exception 'Montant/devise non concordants' using errcode='22023'; end if;
 if v.status='confirmed' and v.provider_reference=p_reference then return v.subscription_id; end if;
 if v.status<>'pending' then raise exception 'État incompatible' using errcode='23505'; end if;
 if v.plan_id is null then raise exception 'Plan historique non relié : réconciliation manuelle' using errcode='22023'; end if;
 perform set_config('dsk.audit_reason','confirmation manuelle : référence vérifiée',true);
 v_subscription:=public.dsk_activate_subscription(v.user_id,v.plan_id);
 update public.payment_transactions set provider_reference=p_reference,status='confirmed',confirmed_at=now(),subscription_id=v_subscription where id=p_payment;
 return v_subscription;
end $$;
revoke all on function public.confirm_payment_manual(uuid,text,bigint,text) from public,anon;
grant execute on function public.confirm_payment_manual(uuid,text,bigint,text) to authenticated;

create or replace function public.apply_payment_event(p_provider text,p_event_id text,p_transaction uuid,
 p_reference text,p_amount bigint,p_currency text,p_status text,p_payload_hash text)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v public.payment_transactions; v_event public.payment_provider_events; v_subscription uuid;
begin
 perform public.dsk_require_service();
 if p_event_id is null or length(p_event_id)=0 or length(p_event_id)>200
  or p_payload_hash is null or p_payload_hash !~ '^[0-9a-f]{64}$' then raise exception 'Événement invalide' using errcode='22023'; end if;
 if p_provider is null or p_provider not in ('unitel_money','afrimoney','bank_transfer')
  or p_amount is null or p_amount<=0 or p_currency is distinct from 'AOA'
  or p_status is null or p_status not in ('confirmed','failed') then raise exception 'Prestataire/montant/devise/statut invalides' using errcode='22023'; end if;
 if p_reference is not null and (length(trim(p_reference))=0 or length(p_reference)>200) then raise exception 'Référence invalide' using errcode='22023'; end if;
 select * into v from public.payment_transactions where id=p_transaction for update;
 if not found then raise exception 'Paiement introuvable' using errcode='P0002'; end if;
 select * into v_event from public.payment_provider_events where provider=p_provider and event_id=p_event_id;
 if found then
  if v_event.payload_hash<>p_payload_hash or v_event.transaction_id<>p_transaction then raise exception 'Événement divergent' using errcode='23505'; end if;
  return jsonb_build_object('duplicate',true,'status',v.status);
 end if;
 if v.provider<>p_provider or v.amount_minor<>p_amount or v.currency_code<>p_currency then raise exception 'Paiement non concordant' using errcode='22023'; end if;
 if v.status not in ('pending','confirmed','failed') then raise exception 'État incompatible' using errcode='23505'; end if;
 if v.status='confirmed' and p_status='failed' then raise exception 'Régression financière interdite' using errcode='23505'; end if;
 if v.status='failed' and p_status='confirmed' then raise exception 'Échec préalable : réconciliation manuelle' using errcode='23505'; end if;
 if v.status='confirmed' and p_reference is not null and v.provider_reference is not null and v.provider_reference<>p_reference then raise exception 'Référence divergente' using errcode='23505'; end if;
 if p_status='confirmed' and v.plan_id is null then raise exception 'Plan historique non relié' using errcode='22023'; end if;
 perform set_config('dsk.payment_event_id',p_event_id,true);
 if p_status='confirmed' and v.status<>'confirmed' then v_subscription:=public.dsk_activate_subscription(v.user_id,v.plan_id); end if;
 update public.payment_transactions set status=p_status,provider_reference=coalesce(p_reference,provider_reference),
  confirmed_at=case when p_status='confirmed' then coalesce(confirmed_at,now()) else confirmed_at end,
  subscription_id=coalesce(v_subscription,subscription_id) where id=p_transaction;
 insert into public.payment_provider_events(provider,event_id,transaction_id,payload_hash)
 values(p_provider,p_event_id,p_transaction,p_payload_hash);
 return jsonb_build_object('duplicate',false,'status',p_status);
end $$;
revoke all on function public.apply_payment_event(text,text,uuid,text,bigint,text,text,text) from public,anon,authenticated;
grant execute on function public.apply_payment_event(text,text,uuid,text,bigint,text,text,text) to service_role;
commit;
