-- DSK MUZIK PULSE
-- Initial Supabase schema draft. NOT APPLIED to any Supabase project.
-- Review and test in a dedicated Supabase project before deployment.

begin;

create or replace function public.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

create table if not exists public.user_profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  display_name text,
  email text,
  country_code text,
  preferred_language text not null default 'fr',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.artist_profiles (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null unique references auth.users(id) on delete cascade,
  artist_name text not null,
  slug text not null unique,
  biography text,
  avatar_path text,
  cover_path text,
  music_genres text[] not null default '{}',
  country_code text,
  social_links jsonb not null default '{}'::jsonb,
  publication_status text not null default 'draft'
    check (publication_status in ('draft', 'pending', 'published', 'rejected', 'suspended')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.media_items (
  id uuid primary key default gen_random_uuid(),
  artist_id uuid not null references public.artist_profiles(id) on delete cascade,
  submitted_by uuid not null references auth.users(id) on delete restrict,
  title text not null,
  description text,
  media_type text not null check (media_type in ('audio', 'video')),
  genre text,
  storage_bucket text,
  storage_path text,
  cover_path text,
  audio_url text,
  cover_url text,
  duration_seconds integer check (duration_seconds is null or duration_seconds >= 0),
  publication_status text not null default 'pending'
    check (publication_status in ('draft', 'pending', 'approved', 'rejected', 'suspended')),
  published_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (storage_bucket, storage_path)
);

create table if not exists public.subscription_plans (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  name text not null,
  price_minor bigint not null default 0 check (price_minor >= 0),
  currency_code text not null default 'AOA',
  billing_period text not null check (billing_period in ('monthly', 'yearly', 'one_time')),
  is_active boolean not null default true,
  features jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create table if not exists public.subscriptions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete restrict,
  plan_id uuid not null references public.subscription_plans(id) on delete restrict,
  status text not null default 'pending'
    check (status in ('pending', 'active', 'past_due', 'cancelled', 'expired')),
  starts_at timestamptz,
  ends_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.payment_transactions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete restrict,
  subscription_id uuid references public.subscriptions(id) on delete restrict,
  plan_code text,
  amount_minor bigint not null check (amount_minor > 0),
  currency_code text not null,
  provider text,
  provider_reference text unique,
  status text not null default 'pending'
    check (status in ('pending', 'confirmed', 'failed', 'refunded')),
  confirmed_at timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists public.tips (
  id uuid primary key default gen_random_uuid(),
  sender_user_id uuid references auth.users(id) on delete set null,
  artist_id uuid not null references public.artist_profiles(id) on delete restrict,
  amount_minor bigint not null check (amount_minor > 0),
  currency_code text not null,
  provider text,
  provider_reference text unique,
  status text not null default 'pending'
    check (status in ('pending', 'confirmed', 'failed', 'refunded')),
  confirmed_at timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists public.promotion_campaigns (
  id uuid primary key default gen_random_uuid(),
  artist_id uuid not null references public.artist_profiles(id) on delete cascade,
  created_by uuid not null references auth.users(id) on delete restrict,
  title text not null,
  description text,
  target_url text,
  status text not null default 'draft'
    check (status in ('draft', 'pending', 'active', 'completed', 'rejected', 'cancelled')),
  starts_at timestamptz,
  ends_at timestamptz,
  budget_minor bigint check (budget_minor is null or budget_minor >= 0),
  currency_code text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- Roles are provisioned only by a trusted administrator/service process.
-- There is deliberately no client INSERT/UPDATE policy on this table.
create table if not exists public.user_roles (
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null check (role in ('admin', 'moderator', 'finance')),
  created_at timestamptz not null default now(),
  primary key (user_id, role)
);

create table if not exists public.admin_audit_logs (
  id bigint generated always as identity primary key,
  actor_user_id uuid references auth.users(id) on delete set null,
  action text not null,
  target_table text,
  target_id text,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

create or replace function public.has_role(required_role text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.user_roles ur
    where ur.user_id = (select auth.uid())
      and ur.role = required_role
  );
$$;

revoke all on function public.has_role(text) from public;
grant execute on function public.has_role(text) to anon, authenticated;

create index if not exists artist_profiles_public_idx
  on public.artist_profiles (publication_status, slug);
create index if not exists media_items_catalog_idx
  on public.media_items (publication_status, published_at desc);
create index if not exists media_items_artist_idx
  on public.media_items (artist_id, created_at desc);
create index if not exists subscriptions_user_idx
  on public.subscriptions (user_id, created_at desc);
create index if not exists payment_transactions_user_idx
  on public.payment_transactions (user_id, created_at desc);
create index if not exists tips_artist_idx
  on public.tips (artist_id, created_at desc);
create index if not exists promotion_campaigns_artist_idx
  on public.promotion_campaigns (artist_id, created_at desc);

do $$
declare
  t text;
begin
  foreach t in array array['user_profiles','artist_profiles','media_items','subscriptions','promotion_campaigns']
  loop
    execute format('drop trigger if exists set_updated_at on public.%I', t);
    execute format('create trigger set_updated_at before update on public.%I for each row execute function public.set_updated_at()', t);
  end loop;
end;
$$;

alter table public.user_profiles enable row level security;
alter table public.artist_profiles enable row level security;
alter table public.media_items enable row level security;
alter table public.subscription_plans enable row level security;
alter table public.subscriptions enable row level security;
alter table public.payment_transactions enable row level security;
alter table public.tips enable row level security;
alter table public.promotion_campaigns enable row level security;
alter table public.user_roles enable row level security;
alter table public.admin_audit_logs enable row level security;

create policy "profile owner reads own private profile"
on public.user_profiles for select to authenticated
using (user_id = (select auth.uid()) or public.has_role('admin'));

create policy "profile owner creates own private profile"
on public.user_profiles for insert to authenticated
with check (user_id = (select auth.uid()));

create policy "profile owner updates own private profile"
on public.user_profiles for update to authenticated
using (user_id = (select auth.uid()) or public.has_role('admin'))
with check (user_id = (select auth.uid()) or public.has_role('admin'));

create policy "published artist profiles are public"
on public.artist_profiles for select to anon, authenticated
using (publication_status = 'published' or user_id = (select auth.uid()) or public.has_role('admin'));

create policy "artist creates own profile"
on public.artist_profiles for insert to authenticated
with check (
  user_id = (select auth.uid())
  and publication_status in ('draft', 'pending')
);

create or replace function public.prevent_artist_status_escalation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if old.user_id = (select auth.uid())
     and new.publication_status is distinct from old.publication_status
     and not public.has_role('admin') then
    raise exception 'Only an administrator can change artist publication status';
  end if;
  return new;
end;
$$;

drop trigger if exists protect_artist_publication_status on public.artist_profiles;
create trigger protect_artist_publication_status
before update on public.artist_profiles
for each row execute function public.prevent_artist_status_escalation();

create policy "artist updates own profile"
on public.artist_profiles for update to authenticated
using (user_id = (select auth.uid()) or public.has_role('admin'))
with check (user_id = (select auth.uid()) or public.has_role('admin'));

create policy "approved media is public"
on public.media_items for select to anon, authenticated
using (
  publication_status = 'approved'
  or submitted_by = (select auth.uid())
  or public.has_role('admin')
  or public.has_role('moderator')
);

create policy "artist submits own media"
on public.media_items for insert to authenticated
with check (
  submitted_by = (select auth.uid())
  and publication_status in ('draft', 'pending')
  and exists (
    select 1 from public.artist_profiles ap
    where ap.id = artist_id and ap.user_id = (select auth.uid())
  )
);

create policy "artist edits own unapproved media"
on public.media_items for update to authenticated
using (
  (submitted_by = (select auth.uid()) and publication_status in ('draft','pending'))
  or public.has_role('admin')
  or public.has_role('moderator')
)
with check (
  (submitted_by = (select auth.uid()) and publication_status in ('draft','pending'))
  or public.has_role('admin')
  or public.has_role('moderator')
);

create policy "active plans are public"
on public.subscription_plans for select to anon, authenticated
using (is_active = true or public.has_role('admin'));

create policy "user reads own subscriptions"
on public.subscriptions for select to authenticated
using (user_id = (select auth.uid()) or public.has_role('admin'));

create policy "user reads own transactions"
on public.payment_transactions for select to authenticated
using (user_id = (select auth.uid()) or public.has_role('admin') or public.has_role('finance'));

create policy "user submits pending payment request"
on public.payment_transactions for insert to authenticated
with check (
  user_id = (select auth.uid())
  and status = 'pending'
  and confirmed_at is null
  and amount_minor > 0
);

create policy "sender reads own tips"
on public.tips for select to authenticated
using (
  sender_user_id = (select auth.uid())
  or public.has_role('admin')
  or public.has_role('finance')
);

create policy "artist reads own received tips"
on public.tips for select to authenticated
using (
  exists (
    select 1 from public.artist_profiles ap
    where ap.id = artist_id and ap.user_id = (select auth.uid())
  )
);

create policy "campaign owner reads own campaigns"
on public.promotion_campaigns for select to authenticated
using (
  created_by = (select auth.uid())
  or public.has_role('admin')
  or public.has_role('moderator')
);

create policy "artist creates own campaigns"
on public.promotion_campaigns for insert to authenticated
with check (
  created_by = (select auth.uid())
  and status = 'draft'
  and exists (
    select 1 from public.artist_profiles ap
    where ap.id = artist_id and ap.user_id = (select auth.uid())
  )
);

create policy "campaign owner updates own drafts"
on public.promotion_campaigns for update to authenticated
using (
  (created_by = (select auth.uid()) and status = 'draft')
  or public.has_role('admin')
  or public.has_role('moderator')
)
with check (
  (created_by = (select auth.uid()) and status = 'draft')
  or public.has_role('admin')
  or public.has_role('moderator')
);

-- No client-facing policies for user_roles or admin_audit_logs.
-- No client write policies for subscriptions, payments or tips:
-- payment state must be changed only by a trusted server/provider webhook.
-- Storage buckets and object policies will be designed separately.

grant select, insert, update on public.user_profiles to authenticated;
grant select, insert, update on public.artist_profiles to authenticated;
grant select, insert, update on public.media_items to authenticated;
grant select on public.artist_profiles, public.media_items, public.subscription_plans to anon;
grant select on public.subscription_plans to authenticated;
grant select on public.subscriptions, public.payment_transactions, public.tips to authenticated;
grant insert on public.payment_transactions to authenticated;
grant select, insert, update on public.promotion_campaigns to authenticated;

commit;
