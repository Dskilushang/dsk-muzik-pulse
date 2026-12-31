-- ARCHIVED: superseded migration; intentionally excluded from Supabase CLI replay.
-- The effective implementation is in later migrations under supabase/migrations/.
-- Kept here for historical review only. Do not execute manually.

begin;

-- Public, read-only role facade for browser clients.
-- The underlying user_roles table remains inaccessible to browser roles.
-- Harden the existing DDL guard. The checked-in historical baseline
-- reconstructs this function locally; this forward migration also replaces
-- the already-deployed fail-open implementation.
create or replace function public.rls_auto_enable()
returns event_trigger
language plpgsql
security definer
set search_path = pg_catalog
as $dsk_rls$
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
$dsk_rls$;

do $dsk_event$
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
$dsk_event$;

create or replace function public.dsk_current_roles()
returns text[]
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    array_agg(ur.role order by ur.role),
    array[]::text[]
  )
  from public.user_roles ur
  where ur.user_id = (select auth.uid());
$$;

revoke all on function public.dsk_current_roles() from public, anon;
grant execute on function public.dsk_current_roles() to authenticated;

-- Trigger functions execute with the caller's privileges. Use the private
-- SECURITY DEFINER helper rather than the revoked public.has_role RPC.
create or replace function public.prevent_artist_status_escalation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if old.user_id = (select auth.uid())
     and new.publication_status is distinct from old.publication_status
     and not private.has_role('admin') then
    raise exception 'Only an administrator can change artist publication status'
      using errcode = '42501';
  end if;
  return new;
end;
$$;


-- Keep privileged workflows on the private role helper as well.
create or replace function public.dsk_moderate_artist(p_id uuid, p_status text, p_reason text default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or not private.has_role('admin') then
    raise exception 'Admin requis' using errcode = '42501';
  end if;
  if p_status is null or p_status not in ('published','rejected','suspended') then
    raise exception 'Statut invalide' using errcode = '22023';
  end if;
  if p_status in ('rejected','suspended') and nullif(trim(coalesce(p_reason,'')),'') is null then
    raise exception 'Motif requis' using errcode = '22023';
  end if;
  perform set_config('dsk.audit_reason',left(coalesce(p_reason,''),500),true);
  update public.artist_profiles set publication_status=p_status where id=p_id;
  if not found then raise exception 'Artiste introuvable' using errcode = 'P0002'; end if;
end;
$$;

create or replace function public.dsk_moderate_media(p_id uuid, p_status text, p_reason text default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or not (private.has_role('admin') or private.has_role('moderator')) then
    raise exception 'Modération requise' using errcode = '42501';
  end if;
  if p_status is null or p_status not in ('approved','rejected','suspended') then
    raise exception 'Statut invalide' using errcode = '22023';
  end if;
  if p_status in ('rejected','suspended') and nullif(trim(coalesce(p_reason,'')),'') is null then
    raise exception 'Motif requis' using errcode = '22023';
  end if;
  perform set_config('dsk.audit_reason',left(coalesce(p_reason,''),500),true);
  update public.media_items set publication_status=p_status where id=p_id;
  if not found then raise exception 'Œuvre introuvable' using errcode = 'P0002'; end if;
end;
$$;

create or replace function public.confirm_payment_manual(
  p_payment uuid,
  p_reference text,
  p_amount bigint,
  p_currency text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v public.payment_transactions;
  v_subscription uuid;
begin
  if auth.uid() is null or not (private.has_role('admin') or private.has_role('finance')) then
    raise exception 'Finance/admin requis' using errcode = '42501';
  end if;
  if nullif(trim(coalesce(p_reference,'')),'') is null or length(p_reference)>200 then
    raise exception 'Référence obligatoire' using errcode = '22023';
  end if;
  if p_amount is null or p_amount<=0 or p_currency is distinct from 'AOA' then
    raise exception 'Montant/devise invalides' using errcode = '22023';
  end if;
  p_reference:=trim(p_reference);
  select * into v from public.payment_transactions where id=p_payment for update;
  if not found then raise exception 'Paiement introuvable' using errcode = 'P0002'; end if;
  if v.amount_minor<>p_amount or v.currency_code<>p_currency then
    raise exception 'Montant/devise non concordants' using errcode = '22023';
  end if;
  if v.status='confirmed' and v.provider_reference=p_reference then return v.subscription_id; end if;
  if v.status<>'pending' then raise exception 'État incompatible' using errcode = '23505'; end if;
  if v.plan_id is null then raise exception 'Plan historique non relié : réconciliation manuelle' using errcode = '22023'; end if;
  perform set_config('dsk.audit_reason','confirmation manuelle : référence vérifiée',true);
  v_subscription:=public.dsk_activate_subscription(v.user_id,v.plan_id);
  update public.payment_transactions
  set provider_reference=p_reference,status='confirmed',confirmed_at=now(),subscription_id=v_subscription
  where id=p_payment;
  return v_subscription;
end;
$$;

commit;
