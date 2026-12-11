-- Big Mart.X marketplace foundation for Supabase/PostgreSQL.
-- Run only in a new project after reviewing it. Never expose the service_role key in browser code.

create extension if not exists pgcrypto;

create table if not exists public.bmx_profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default '',
  role text not null default 'customer' check (role in ('customer','seller','admin')),
  seller_status text not null default 'not_applied' check (seller_status in ('not_applied','pending','approved','rejected')),
  created_at timestamptz not null default now()
);

create table if not exists public.bmx_seller_applications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  store_name text not null,
  description text not null default '',
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  created_at timestamptz not null default now(),
  reviewed_at timestamptz,
  reviewed_by uuid references auth.users(id)
);

create table if not exists public.bmx_listings (
  id uuid primary key default gen_random_uuid(),
  seller_id uuid not null references auth.users(id) on delete cascade,
  title text not null,
  description text not null,
  game_title text,
  platform text,
  game_version text,
  price_usd numeric(12,2) not null check (price_usd > 0),
  storage_path text,
  status text not null default 'draft' check (status in ('draft','pending_review','active','rejected','removed')),
  rights_confirmed boolean not null default false,
  created_at timestamptz not null default now(),
  reviewed_at timestamptz,
  reviewed_by uuid references auth.users(id)
);

create table if not exists public.bmx_orders (
  id uuid primary key default gen_random_uuid(),
  buyer_id uuid not null references auth.users(id),
  status text not null default 'pending' check (status in ('pending','paid','failed','refunded')),
  subtotal_usd numeric(12,2) not null check (subtotal_usd >= 0),
  discount_rate numeric(5,4) not null default 0 check (discount_rate between 0 and 0.30),
  discount_usd numeric(12,2) not null default 0 check (discount_usd >= 0),
  total_usd numeric(12,2) not null check (total_usd >= 0),
  payment_provider text,
  provider_reference text,
  paid_at timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists public.bmx_order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.bmx_orders(id) on delete cascade,
  listing_id uuid references public.bmx_listings(id),
  title_snapshot text not null,
  price_usd numeric(12,2) not null check (price_usd >= 0),
  quantity integer not null default 1 check (quantity > 0)
);

create table if not exists public.bmx_download_entitlements (
  id uuid primary key default gen_random_uuid(),
  buyer_id uuid not null references auth.users(id) on delete cascade,
  order_item_id uuid not null references public.bmx_order_items(id) on delete cascade,
  created_at timestamptz not null default now(),
  unique (buyer_id, order_item_id)
);

create table if not exists public.bmx_settings (
  key text primary key,
  value jsonb not null,
  updated_at timestamptz not null default now()
);
insert into public.bmx_settings(key,value) values
 ('loyalty_min_paid_orders','5'::jsonb),
 ('loyalty_discount_rate','0.30'::jsonb)
on conflict (key) do nothing;

-- Automatically create a basic profile on sign-up. The client cannot choose an admin role.
create or replace function public.bmx_on_auth_user_created()
returns trigger language plpgsql security definer set search_path=public as $$
begin
  insert into public.bmx_profiles(id,display_name,role)
  values(new.id, coalesce(new.raw_user_meta_data->>'display_name',''), 'customer')
  on conflict (id) do nothing;
  return new;
end; $$;
drop trigger if exists bmx_auth_user_created on auth.users;
create trigger bmx_auth_user_created after insert on auth.users
for each row execute procedure public.bmx_on_auth_user_created();

create or replace function public.bmx_is_admin()
returns boolean language sql stable security definer set search_path=public as $$
  select exists(select 1 from public.bmx_profiles where id=auth.uid() and role='admin');
$$;

-- Only an existing admin can promote another authenticated account.
create or replace function public.bmx_promote_user_to_admin(target_user uuid)
returns void language plpgsql security definer set search_path=public as $$
begin
  if auth.uid() is null or not public.bmx_is_admin() then
    raise exception 'admin permission required' using errcode='42501';
  end if;
  update public.bmx_profiles set role='admin' where id=target_user;
  if not found then raise exception 'target profile not found'; end if;
end; $$;
revoke all on function public.bmx_promote_user_to_admin(uuid) from public;
grant execute on function public.bmx_promote_user_to_admin(uuid) to authenticated;


-- Admin reviews seller applications and updates the protected seller role.
create or replace function public.bmx_review_seller_application(app_id uuid, decision text)
returns void language plpgsql security definer set search_path=public as $$
declare applicant uuid;
begin
  if auth.uid() is null or not public.bmx_is_admin() then
    raise exception 'admin permission required' using errcode='42501';
  end if;
  if decision not in ('approved','rejected') then raise exception 'invalid decision'; end if;
  select user_id into applicant from public.bmx_seller_applications where id=app_id;
  if applicant is null then raise exception 'application not found'; end if;
  update public.bmx_seller_applications set status=decision,reviewed_at=now(),reviewed_by=auth.uid() where id=app_id;
  update public.bmx_profiles set seller_status=decision, role=case when decision='approved' and role='customer' then 'seller' else role end where id=applicant;
end; $$;
revoke all on function public.bmx_review_seller_application(uuid,text) from public;
grant execute on function public.bmx_review_seller_application(uuid,text) to authenticated;

-- Returns the server-authoritative discount. Client-provided discount values must never be trusted.
create or replace function public.bmx_loyalty_discount(target_user uuid)
returns numeric language plpgsql stable security definer set search_path=public as $$
declare min_orders integer; rate numeric; paid_count integer;
begin
  if auth.uid() is distinct from target_user and not public.bmx_is_admin() then
    raise exception 'not allowed' using errcode='42501';
  end if;
  select coalesce((value#>>'{}')::integer,5) into min_orders from public.bmx_settings where key='loyalty_min_paid_orders';
  select coalesce((value#>>'{}')::numeric,0.30) into rate from public.bmx_settings where key='loyalty_discount_rate';
  select count(*) into paid_count from public.bmx_orders where buyer_id=target_user and status='paid';
  if paid_count >= min_orders then return least(rate,0.30); end if;
  return 0;
end; $$;
revoke all on function public.bmx_loyalty_discount(uuid) from public;
grant execute on function public.bmx_loyalty_discount(uuid) to authenticated;

alter table public.bmx_profiles enable row level security;
alter table public.bmx_seller_applications enable row level security;
alter table public.bmx_listings enable row level security;
alter table public.bmx_orders enable row level security;
alter table public.bmx_order_items enable row level security;
alter table public.bmx_download_entitlements enable row level security;
alter table public.bmx_settings enable row level security;

-- Users can read their own profile; admins can read all. No client-side role editing.
create policy "profile self or admin read" on public.bmx_profiles for select to authenticated
using (id=auth.uid() or public.bmx_is_admin());
create policy "profile self display update" on public.bmx_profiles for update to authenticated
using (id=auth.uid() or public.bmx_is_admin()) with check (id=auth.uid() or public.bmx_is_admin());
revoke update(role,seller_status) on public.bmx_profiles from authenticated;
grant update(display_name) on public.bmx_profiles to authenticated;

create policy "seller application own read" on public.bmx_seller_applications for select to authenticated
using (user_id=auth.uid() or public.bmx_is_admin());
create policy "seller application own create" on public.bmx_seller_applications for insert to authenticated
with check (user_id=auth.uid());
create policy "admin reviews seller applications" on public.bmx_seller_applications for update to authenticated
using (public.bmx_is_admin()) with check (public.bmx_is_admin());

create policy "active listings public read" on public.bmx_listings for select to anon,authenticated
using (status='active' or seller_id=auth.uid() or public.bmx_is_admin());
create policy "approved seller creates own listing" on public.bmx_listings for insert to authenticated
with check (seller_id=auth.uid() and rights_confirmed=true and exists(select 1 from public.bmx_profiles p where p.id=auth.uid() and p.seller_status='approved' and p.role in ('seller','admin')));
create policy "seller edits own nonactive listing" on public.bmx_listings for update to authenticated
using (seller_id=auth.uid() and status in ('draft','rejected') or public.bmx_is_admin())
with check (seller_id=auth.uid() and status in ('draft','pending_review','rejected') or public.bmx_is_admin());

create policy "buyer sees own orders" on public.bmx_orders for select to authenticated
using (buyer_id=auth.uid() or public.bmx_is_admin());
create policy "buyer sees own order items" on public.bmx_order_items for select to authenticated
using (exists(select 1 from public.bmx_orders o where o.id=order_id and (o.buyer_id=auth.uid() or public.bmx_is_admin())));
create policy "buyer sees own download entitlements" on public.bmx_download_entitlements for select to authenticated
using (buyer_id=auth.uid() or public.bmx_is_admin());
create policy "settings public read" on public.bmx_settings for select to anon,authenticated using (true);
create policy "admin manages settings" on public.bmx_settings for all to authenticated
using (public.bmx_is_admin()) with check (public.bmx_is_admin());

-- FIRST ADMIN BOOTSTRAP (run manually in Supabase SQL Editor as the project owner):
-- 1) Create/sign up your own account through Supabase Auth.
-- 2) Find its UUID in Authentication > Users.
-- 3) Run this one-time statement with that exact UUID:
--    update public.bmx_profiles set role='admin' where id='YOUR-AUTH-USER-UUID';
-- Do not expose this SQL Editor access to public users. After this, use bmx_promote_user_to_admin().

-- IMPORTANT operational rules:
-- 1) Only a trusted Edge Function/webhook using service_role may create/mark paid orders.
-- 2) Recalculate discount with bmx_loyalty_discount(authenticated_user_id) on the server.
-- 3) Release private storage signed URLs only for paid order entitlements.
-- 4) Never upload commercial game files unless the seller has distribution rights.
-- 5) Use a private Supabase Storage bucket; never expose storage_path as a public URL.
