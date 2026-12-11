-- Big Mart.X player tiers, daily download quotas, searchable catalogue and safer chat.
-- Apply after migrations 001-003. Test in a separate Supabase project first.

-- Keep legacy Elite records working while introducing the requested player tiers.
alter table public.bmx_subscriptions drop constraint if exists bmx_subscriptions_plan_code_check;
alter table public.bmx_subscriptions add constraint bmx_subscriptions_plan_code_check
  check (plan_code in ('plus','king','king_player','elite'));

-- Public gamer profile cosmetics. The client can only change these through a checked RPC.
alter table public.bmx_public_profiles
  add column if not exists theme_key text not null default 'classic',
  add column if not exists name_tag text not null default '',
  add column if not exists chat_font text not null default 'system';

-- Every issued download is counted once per entitlement per UTC day.
create table if not exists public.bmx_download_usage (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  entitlement_id uuid not null references public.bmx_download_entitlements(id) on delete cascade,
  usage_day date not null default (timezone('utc', now()))::date,
  created_at timestamptz not null default now(),
  unique(user_id, entitlement_id, usage_day)
);
create index if not exists bmx_download_usage_user_day_idx
  on public.bmx_download_usage(user_id,usage_day);
alter table public.bmx_download_usage enable row level security;
create policy "users read own download usage" on public.bmx_download_usage
  for select to authenticated using(user_id=auth.uid() or public.bmx_is_admin());
grant select on public.bmx_download_usage to authenticated;
revoke insert,update,delete on public.bmx_download_usage from anon,authenticated;

-- Player = 2/day; Plus = 5/day; King = 15/day; King of Players = 30/day.
-- Elite remains a legacy alias with the top-tier allowance.
create or replace function public.bmx_player_tier(target_user uuid default auth.uid())
returns text language plpgsql stable security definer set search_path=public,pg_temp as $$
declare tier text;
begin
  if target_user is null or (auth.uid() is distinct from target_user and not public.bmx_is_admin()) then
    raise exception 'not allowed' using errcode='42501';
  end if;
  select s.plan_code into tier from public.bmx_subscriptions s
   where s.user_id=target_user and s.status='active'
     and (s.ends_at is null or s.ends_at > now())
   order by case s.plan_code when 'king_player' then 4 when 'elite' then 4 when 'king' then 3 when 'plus' then 2 else 1 end desc,
            s.ends_at desc nulls first limit 1;
  return coalesce(tier,'player');
end; $$;
revoke all on function public.bmx_player_tier(uuid) from public;
grant execute on function public.bmx_player_tier(uuid) to authenticated;

create or replace function public.bmx_get_download_quota()
returns jsonb language plpgsql stable security definer set search_path=public,pg_temp as $$
declare tier text; cap integer; used_count integer; today_utc date;
begin
  if auth.uid() is null then raise exception 'sign in required' using errcode='28000'; end if;
  tier := public.bmx_player_tier(auth.uid());
  cap := case tier when 'plus' then 5 when 'king' then 15 when 'king_player' then 30 when 'elite' then 30 else 2 end;
  today_utc := (timezone('utc',now()))::date;
  select count(*) into used_count from public.bmx_download_usage
   where user_id=auth.uid() and usage_day=today_utc;
  return jsonb_build_object('tier',tier,'daily_limit',cap,'used',used_count,
    'remaining',greatest(cap-used_count,0),'resets_at',((today_utc+1)::timestamp at time zone 'UTC'));
end; $$;
revoke all on function public.bmx_get_download_quota() from public;
grant execute on function public.bmx_get_download_quota() to authenticated;

-- Called only by the trusted get-download Edge Function after it has verified a paid entitlement.
-- The unique row makes repeat clicks for the same entitlement on the same UTC day idempotent.
create or replace function public.bmx_claim_download_quota(p_entitlement_id uuid)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare tier text; cap integer; used_count integer; today_utc date; valid_entitlement boolean;
begin
  if auth.uid() is null then raise exception 'sign in required' using errcode='28000'; end if;
  select exists(
    select 1 from public.bmx_download_entitlements e
    join public.bmx_order_items oi on oi.id=e.order_item_id
    join public.bmx_orders o on o.id=oi.order_id
    where e.id=p_entitlement_id and e.buyer_id=auth.uid() and o.buyer_id=auth.uid() and o.status='paid'
  ) into valid_entitlement;
  if not valid_entitlement then raise exception 'valid paid entitlement required' using errcode='42501'; end if;
  tier := public.bmx_player_tier(auth.uid());
  cap := case tier when 'plus' then 5 when 'king' then 15 when 'king_player' then 30 when 'elite' then 30 else 2 end;
  today_utc := (timezone('utc',now()))::date;
  perform pg_advisory_xact_lock(hashtextextended(auth.uid()::text || ':' || today_utc::text,0));
  if exists(select 1 from public.bmx_download_usage where user_id=auth.uid() and entitlement_id=p_entitlement_id and usage_day=today_utc) then
    select count(*) into used_count from public.bmx_download_usage where user_id=auth.uid() and usage_day=today_utc;
    return jsonb_build_object('allowed',true,'already_counted',true,'tier',tier,'daily_limit',cap,'used',used_count,'remaining',greatest(cap-used_count,0));
  end if;
  select count(*) into used_count from public.bmx_download_usage where user_id=auth.uid() and usage_day=today_utc;
  if used_count >= cap then
    return jsonb_build_object('allowed',false,'tier',tier,'daily_limit',cap,'used',used_count,'remaining',0);
  end if;
  insert into public.bmx_download_usage(user_id,entitlement_id,usage_day)
    values(auth.uid(),p_entitlement_id,today_utc) on conflict do nothing;
  select count(*) into used_count from public.bmx_download_usage where user_id=auth.uid() and usage_day=today_utc;
  return jsonb_build_object('allowed',true,'already_counted',false,'tier',tier,'daily_limit',cap,'used',used_count,'remaining',greatest(cap-used_count,0));
end; $$;
revoke all on function public.bmx_claim_download_quota(uuid) from public;
grant execute on function public.bmx_claim_download_quota(uuid) to authenticated;

-- Cosmetic profile changes are allow-listed and cannot grant a paid tier or staff role.
create or replace function public.bmx_update_player_style(p_gamer_tag text, p_bio text, p_theme text, p_name_tag text, p_chat_font text)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare tier text;
begin
  if auth.uid() is null then raise exception 'sign in required' using errcode='28000'; end if;
  tier := public.bmx_player_tier(auth.uid());
  if char_length(coalesce(p_gamer_tag,'')) > 32 or char_length(coalesce(p_bio,'')) > 240 then raise exception 'profile text too long'; end if;
  if p_theme not in ('classic','midnight','neon','royal') then raise exception 'invalid theme'; end if;
  if p_chat_font not in ('system','orbitron','oxanium','mono') then raise exception 'invalid font'; end if;
  if tier='player' and (p_theme<>'classic' or p_name_tag<>'' or p_chat_font<>'system') then
    raise exception 'paid membership required for profile cosmetics' using errcode='42501';
  end if;
  if tier='plus' and p_name_tag<>'' then raise exception 'King tier required for name tags' using errcode='42501'; end if;
  if tier in ('king','king_player','elite') and char_length(coalesce(p_name_tag,''))>18 then raise exception 'tag too long'; end if;
  update public.bmx_public_profiles set gamer_tag=coalesce(p_gamer_tag,''),bio=coalesce(p_bio,''),
    theme_key=p_theme,name_tag=coalesce(p_name_tag,''),chat_font=p_chat_font,updated_at=now()
   where user_id=auth.uid();
  if not found then raise exception 'profile not found'; end if;
end; $$;
revoke all on function public.bmx_update_player_style(text,text,text,text,text) from public;
grant execute on function public.bmx_update_player_style(text,text,text,text,text) to authenticated;

-- All players can chat. Paid tiers receive larger messages and faster posting allowances.
alter table public.bmx_chat_messages drop constraint if exists bmx_chat_messages_body_check;
alter table public.bmx_chat_messages add constraint bmx_chat_messages_body_check check (char_length(body) between 1 and 2400);
alter table public.bmx_chat_messages
  add column if not exists font_key text not null default 'system',
  add column if not exists name_effect text not null default 'none';

create or replace function public.bmx_send_chat_message(p_channel uuid, p_body text, p_font text default 'system', p_name_effect text default 'none')
returns public.bmx_chat_messages language plpgsql security definer set search_path=public,pg_temp as $$
declare tier text; max_chars integer; max_per_minute integer; recent_count integer; result public.bmx_chat_messages;
begin
  if auth.uid() is null then raise exception 'sign in required' using errcode='28000'; end if;
  tier := public.bmx_player_tier(auth.uid());
  max_chars := case tier when 'plus' then 1200 when 'king' then 1800 when 'king_player' then 2400 when 'elite' then 2400 else 500 end;
  max_per_minute := case tier when 'plus' then 20 when 'king' then 35 when 'king_player' then 50 when 'elite' then 50 else 8 end;
  if char_length(trim(coalesce(p_body,''))) < 1 or char_length(p_body)>max_chars then raise exception 'message length limit exceeded'; end if;
  if p_font not in ('system','orbitron','oxanium','mono') then raise exception 'invalid font'; end if;
  if tier='player' and p_font<>'system' then raise exception 'Plus membership required for chat fonts' using errcode='42501'; end if;
  if p_name_effect not in ('none','glow','royal','legend') then raise exception 'invalid name effect'; end if;
  if p_name_effect<>'none' and tier not in ('king','king_player','elite') then raise exception 'King membership required for name effects' using errcode='42501'; end if;
  select count(*) into recent_count from public.bmx_chat_messages
   where user_id=auth.uid() and created_at > now()-interval '1 minute';
  if recent_count>=max_per_minute then raise exception 'chat rate limit reached' using errcode='P0001'; end if;
  if not exists(select 1 from public.bmx_chat_channels c where c.id=p_channel and
     (c.visibility='public' or exists(select 1 from public.bmx_chat_members m where m.channel_id=c.id and m.user_id=auth.uid()))) then
    raise exception 'channel access denied' using errcode='42501';
  end if;
  insert into public.bmx_chat_messages(channel_id,user_id,body,font_key,name_effect)
    values(p_channel,auth.uid(),trim(p_body),case when tier='player' then 'system' else p_font end,
      case when tier in ('king','king_player','elite') then p_name_effect else 'none' end)
    returning * into result;
  return result;
end; $$;
revoke all on function public.bmx_send_chat_message(uuid,text,text,text) from public;
grant execute on function public.bmx_send_chat_message(uuid,text,text,text) to authenticated;

-- Remove direct message writes so chat style and rate limits cannot be bypassed.
drop policy if exists "members send chat messages" on public.bmx_chat_messages;
revoke insert on public.bmx_chat_messages from anon,authenticated;
grant select on public.bmx_chat_messages to authenticated;

-- Fast title/game/platform search for active public listings.
create index if not exists bmx_listings_active_search_idx on public.bmx_listings using gin (
  to_tsvector('simple', coalesce(title,'') || ' ' || coalesce(game_title,'') || ' ' || coalesce(platform,'') || ' ' || coalesce(description,''))
) where status='active';
create or replace function public.bmx_search_games(p_query text, p_limit integer default 30)
returns table(id uuid,title text,description text,game_title text,platform text,game_version text,price_usd numeric,created_at timestamptz)
language sql stable security invoker set search_path=public,pg_temp as $$
  select l.id,l.title,l.description,l.game_title,l.platform,l.game_version,l.price_usd,l.created_at
   from public.bmx_listings l
   where l.status='active'
     and (nullif(trim(p_query),'') is null or to_tsvector('simple',coalesce(l.title,'') || ' ' || coalesce(l.game_title,'') || ' ' || coalesce(l.platform,'') || ' ' || coalesce(l.description,'')) @@ plainto_tsquery('simple',trim(p_query))
       or l.title ilike '%'||trim(p_query)||'%' or coalesce(l.game_title,'') ilike '%'||trim(p_query)||'%')
   order by l.created_at desc limit least(greatest(coalesce(p_limit,30),1),50);
$$;
revoke all on function public.bmx_search_games(text,integer) from public;
grant execute on function public.bmx_search_games(text,integer) to anon,authenticated;

-- Publish chat messages through Realtime. Configure the bmx_chat_messages table in
-- Supabase Realtime publication and use private channels / authorization before launch.

insert into public.bmx_settings(key,value) values
 ('player_daily_download_limit','2'::jsonb),
 ('plus_daily_download_limit','5'::jsonb),
 ('king_daily_download_limit','15'::jsonb),
 ('king_player_daily_download_limit','30'::jsonb)
on conflict(key) do nothing;


-- Explicit read grants for the community UI. RLS remains the access-control boundary.
grant select on public.bmx_chat_channels to anon,authenticated;
grant select on public.bmx_chat_members to authenticated;
grant select on public.bmx_chat_messages to authenticated;

-- Add chat rows to Supabase Realtime publication when the publication exists.
do $$
begin
  if exists(select 1 from pg_publication where pubname='supabase_realtime')
     and not exists(select 1 from pg_publication_tables where pubname='supabase_realtime' and schemaname='public' and tablename='bmx_chat_messages') then
    alter publication supabase_realtime add table public.bmx_chat_messages;
  end if;
end $$;
