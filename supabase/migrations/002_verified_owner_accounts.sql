-- Big Mart.X: verified owner accounts.
-- Run AFTER 001_marketplace_roles_loyalty.sql in Supabase SQL Editor.
-- Owner email addresses are intentionally NOT hard-coded in this public migration.

-- Extend the protected role set.
alter table public.bmx_profiles drop constraint if exists bmx_profiles_role_check;
alter table public.bmx_profiles add constraint bmx_profiles_role_check
  check (role in ('customer','seller','admin','owner'));

-- Keep the allow-list in a non-public schema. No anon/authenticated access.
create schema if not exists bmx_private;
revoke all on schema bmx_private from public, anon, authenticated;
create table if not exists bmx_private.owner_email_allowlist (
  email text primary key check (email = lower(trim(email))),
  added_at timestamptz not null default now()
);
revoke all on bmx_private.owner_email_allowlist from public, anon, authenticated;

-- Only an email-confirmed account whose address is in the private allow-list
-- can receive the owner role. Client-supplied user metadata is never trusted.
create or replace function public.bmx_sync_verified_owner()
returns trigger
language plpgsql
security definer
set search_path = public, bmx_private, pg_temp
as $$
begin
  if new.email is not null
     and new.email_confirmed_at is not null
     and exists (
       select 1 from bmx_private.owner_email_allowlist a
       where a.email = lower(trim(new.email))
     ) then
    insert into public.bmx_profiles(id, display_name, role)
    values(new.id, coalesce(new.raw_user_meta_data->>'display_name',''), 'owner')
    on conflict (id) do update set role='owner';
  end if;
  return new;
end;
$$;
revoke all on function public.bmx_sync_verified_owner() from public, anon, authenticated;

drop trigger if exists bmx_sync_verified_owner on auth.users;
create trigger bmx_sync_verified_owner
  after insert or update of email, email_confirmed_at on auth.users
  for each row execute procedure public.bmx_sync_verified_owner();

-- Owners and admins can pass protected administrative RLS checks.
create or replace function public.bmx_is_admin()
returns boolean
language sql stable security definer set search_path=public, pg_temp
as $$
  select exists (
    select 1 from public.bmx_profiles
    where id=auth.uid() and role in ('admin','owner')
  );
$$;

-- Only an owner can grant or revoke admin access. No client-side role editing.
create or replace function public.bmx_set_admin(target_user uuid, make_admin boolean)
returns void
language plpgsql security definer set search_path=public, pg_temp
as $$
begin
  if auth.uid() is null or not exists (
    select 1 from public.bmx_profiles where id=auth.uid() and role='owner'
  ) then
    raise exception 'owner permission required' using errcode='42501';
  end if;
  if target_user is null then raise exception 'target user required'; end if;
  update public.bmx_profiles
    set role = case when make_admin then 'admin' else 'customer' end
    where id=target_user and role <> 'owner';
  if not found then raise exception 'target profile not found or protected owner account'; end if;
end;
$$;
revoke all on function public.bmx_set_admin(uuid,boolean) from public, anon;
grant execute on function public.bmx_set_admin(uuid,boolean) to authenticated;

-- Owner can manage admin accounts; admins cannot promote themselves or owners.
comment on table bmx_private.owner_email_allowlist is
  'Private allow-list of verified Big Mart.X owner emails. Manage only in Supabase SQL Editor.';
