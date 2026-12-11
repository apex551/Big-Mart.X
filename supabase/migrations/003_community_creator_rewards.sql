-- Big Mart.X community, public gamer profiles, creator rewards and owner publishing.
-- Apply only after migrations 001 and 002. Review and test in a staging Supabase project first.

-- Owners may publish without the seller-application gate. Every listing still enters
-- moderation; ownership never bypasses rights confirmation or publication review.
drop policy if exists "approved seller creates own listing" on public.bmx_listings;
create policy "approved sellers and owners submit listings" on public.bmx_listings
for insert to authenticated
with check (
  seller_id = auth.uid()
  and rights_confirmed = true
  and exists (
    select 1 from public.bmx_profiles p
    where p.id = auth.uid()
      and (
        (p.role in ('seller','admin') and p.seller_status = 'approved')
        or p.role = 'owner'
      )
  )
);

-- Public gamer identity is separated from private authentication/profile data.
create table if not exists public.bmx_public_profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  gamer_tag text not null default '' check (char_length(gamer_tag) <= 32),
  bio text not null default '' check (char_length(bio) <= 240),
  avatar_url text,
  preferred_language text not null default 'en' check (char_length(preferred_language) between 2 and 12),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create or replace function public.bmx_sync_public_profile()
returns trigger language plpgsql security definer set search_path=public,pg_temp as $$
begin
  insert into public.bmx_public_profiles(user_id,gamer_tag)
  values(new.id,coalesce(nullif(new.display_name,''),'Player'))
  on conflict(user_id) do nothing;
  return new;
end; $$;
revoke all on function public.bmx_sync_public_profile() from public,anon,authenticated;
drop trigger if exists bmx_public_profile_after_profile on public.bmx_profiles;
create trigger bmx_public_profile_after_profile
after insert on public.bmx_profiles for each row execute procedure public.bmx_sync_public_profile();
insert into public.bmx_public_profiles(user_id,gamer_tag)
select id,coalesce(nullif(display_name,''),'Player') from public.bmx_profiles
on conflict(user_id) do nothing;

alter table public.bmx_public_profiles enable row level security;
drop policy if exists "public gamer profiles are readable" on public.bmx_public_profiles;
create policy "public gamer profiles are readable" on public.bmx_public_profiles
for select to anon,authenticated using (true);
drop policy if exists "users update their gamer profile" on public.bmx_public_profiles;
create policy "users update their gamer profile" on public.bmx_public_profiles
for update to authenticated using(user_id=auth.uid()) with check(user_id=auth.uid());
grant select on public.bmx_public_profiles to anon,authenticated;
grant update(gamer_tag,bio,avatar_url,preferred_language) on public.bmx_public_profiles to authenticated;

-- Public gaming chat. Private channels are readable only by channel members.
create table if not exists public.bmx_chat_channels (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique,
  title text not null check (char_length(title) between 2 and 60),
  description text not null default '' check (char_length(description) <= 240),
  visibility text not null default 'public' check (visibility in ('public','private')),
  created_by uuid references auth.users(id),
  created_at timestamptz not null default now()
);
create table if not exists public.bmx_chat_members (
  channel_id uuid not null references public.bmx_chat_channels(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  joined_at timestamptz not null default now(),
  primary key(channel_id,user_id)
);
create table if not exists public.bmx_chat_messages (
  id uuid primary key default gen_random_uuid(),
  channel_id uuid not null references public.bmx_chat_channels(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  body text not null check (char_length(body) between 1 and 1500),
  status text not null default 'visible' check (status in ('visible','hidden','removed')),
  created_at timestamptz not null default now(),
  edited_at timestamptz
);
create index if not exists bmx_chat_messages_channel_time_idx
  on public.bmx_chat_messages(channel_id,created_at desc);

insert into public.bmx_chat_channels(slug,title,description,visibility)
values ('general','General Lobby','Meet other players and talk about games.','public')
on conflict(slug) do nothing;

alter table public.bmx_chat_channels enable row level security;
alter table public.bmx_chat_members enable row level security;
alter table public.bmx_chat_messages enable row level security;
create policy "public channels or member channels read" on public.bmx_chat_channels
for select to authenticated using (
  visibility='public' or exists(select 1 from public.bmx_chat_members m where m.channel_id=id and m.user_id=auth.uid())
);
create policy "public channels visible to guests" on public.bmx_chat_channels
for select to anon using (visibility='public');
create policy "members read own memberships" on public.bmx_chat_members
for select to authenticated using(user_id=auth.uid() or public.bmx_is_admin());
create policy "public chat messages readable" on public.bmx_chat_messages
for select to authenticated using (
  status='visible' and exists(
    select 1 from public.bmx_chat_channels c where c.id=channel_id and
    (c.visibility='public' or exists(select 1 from public.bmx_chat_members m where m.channel_id=c.id and m.user_id=auth.uid()))
  )
);
create policy "members send chat messages" on public.bmx_chat_messages
for insert to authenticated with check (
  user_id=auth.uid() and exists(
    select 1 from public.bmx_chat_channels c where c.id=channel_id and
    (c.visibility='public' or exists(select 1 from public.bmx_chat_members m where m.channel_id=c.id and m.user_id=auth.uid()))
  )
);
create policy "authors edit own visible messages" on public.bmx_chat_messages
for update to authenticated using(user_id=auth.uid() and status='visible')
with check(user_id=auth.uid() and status='visible');
create policy "admins moderate chat messages" on public.bmx_chat_messages
for update to authenticated using(public.bmx_is_admin())
with check(public.bmx_is_admin());

-- Reports let players flag chat or listings for human moderation.
create table if not exists public.bmx_content_reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid not null references auth.users(id) on delete cascade,
  target_type text not null check(target_type in ('chat_message','listing','profile')),
  target_id uuid not null,
  reason text not null check(char_length(reason) between 3 and 500),
  status text not null default 'open' check(status in ('open','reviewing','resolved','dismissed')),
  created_at timestamptz not null default now(),
  reviewed_at timestamptz,
  reviewed_by uuid references auth.users(id)
);
alter table public.bmx_content_reports enable row level security;
create policy "users create own content reports" on public.bmx_content_reports
for insert to authenticated with check(reporter_id=auth.uid());
create policy "users read own reports and admins read all" on public.bmx_content_reports
for select to authenticated using(reporter_id=auth.uid() or public.bmx_is_admin());
create policy "admins review reports" on public.bmx_content_reports
for update to authenticated using(public.bmx_is_admin()) with check(public.bmx_is_admin());

-- Two approved, active, rights-confirmed listings earn a configurable discount
-- on one Plus purchase. The trusted webhook records redemption after payment.
create table if not exists public.bmx_creator_reward_redemptions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  order_id uuid not null unique references public.bmx_orders(id) on delete cascade,
  redeemed_at timestamptz not null default now()
);
alter table public.bmx_creator_reward_redemptions enable row level security;
create policy "users read own creator reward redemptions" on public.bmx_creator_reward_redemptions
for select to authenticated using(user_id=auth.uid() or public.bmx_is_admin());
revoke insert,update,delete on public.bmx_creator_reward_redemptions from anon,authenticated;
grant select on public.bmx_creator_reward_redemptions to authenticated;

insert into public.bmx_settings(key,value) values
 ('creator_plus_min_approved_listings','2'::jsonb),
 ('creator_plus_discount_rate','0.10'::jsonb)
on conflict(key) do nothing;

create or replace function public.bmx_creator_plus_discount(target_user uuid)
returns numeric language plpgsql stable security definer set search_path=public,pg_temp as $$
declare required_count integer; reward_rate numeric; approved_count integer;
begin
  if auth.uid() is distinct from target_user and not public.bmx_is_admin() then
    raise exception 'not allowed' using errcode='42501';
  end if;
  select coalesce((value#>>'{}')::integer,2) into required_count
    from public.bmx_settings where key='creator_plus_min_approved_listings';
  select coalesce((value#>>'{}')::numeric,0.10) into reward_rate
    from public.bmx_settings where key='creator_plus_discount_rate';
  if exists(select 1 from public.bmx_creator_reward_redemptions where user_id=target_user) then return 0; end if;
  select count(*) into approved_count from public.bmx_listings
    where seller_id=target_user and status='active' and rights_confirmed=true;
  if approved_count >= required_count then return least(greatest(reward_rate,0),0.30); end if;
  return 0;
end; $$;
revoke all on function public.bmx_creator_plus_discount(uuid) from public;
grant execute on function public.bmx_creator_plus_discount(uuid) to authenticated;

-- Subscription records are written only by trusted server/webhook code (service_role).
create table if not exists public.bmx_subscriptions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  plan_code text not null check(plan_code in ('plus','elite')),
  status text not null default 'pending' check(status in ('pending','active','expired','cancelled','refunded')),
  starts_at timestamptz,
  ends_at timestamptz,
  provider text,
  provider_reference text,
  created_at timestamptz not null default now(),
  check(ends_at is null or starts_at is null or ends_at > starts_at)
);
create index if not exists bmx_subscriptions_user_status_idx
  on public.bmx_subscriptions(user_id,status,ends_at desc);
alter table public.bmx_subscriptions enable row level security;
create policy "users read own subscriptions" on public.bmx_subscriptions
for select to authenticated using(user_id=auth.uid() or public.bmx_is_admin());
grant select on public.bmx_subscriptions to authenticated;
revoke insert,update,delete on public.bmx_subscriptions from anon,authenticated;

-- Important: no AI moderation is enabled here. Uploads and chat require human
-- review/report handling until a separately reviewed moderation service is added.
-- File uploads must remain private/quarantined until malware and rights checks pass.
