# Big Mart.X — Gaming Marketplace

A responsive gaming marketplace frontend and Supabase backend foundation for authorized game downloads, game add-ons, mods, guides, subscriptions, and seller listings. No AI feature is included.

## Project contents

- `index.html` — existing storefront interface and preview interactions.
- `supabase/migrations/001_marketplace_roles_loyalty.sql` — profiles, seller applications, listings, orders, entitlements, RLS policies, and loyalty calculation.
- `supabase/migrations/002_verified_owner_accounts.sql` — private verified-owner allow-list and owner-controlled admin promotion.
- `docs/PRODUCTION_READINESS.md` — setup and production launch checklist.

## Important status

This is **not yet ready to accept real payments or distribute private downloads**. The current storefront still contains preview/local-device account and seller flows. Configure Supabase Auth, private Storage, Edge Functions, a supported payment provider, moderation, and hosting before public transactional launch. GitHub Pages is static hosting and cannot provide those server-side security guarantees.

## Owner accounts

Apply both SQL migrations in order, create the two intended accounts in Supabase Auth, verify both inboxes, then add their exact addresses to `bmx_private.owner_email_allowlist` using the SQL Editor. The addresses are deliberately not embedded in this public repository. See `docs/PRODUCTION_READINESS.md`.

## Never commit secrets

Do not put service-role keys, payment/webhook secrets, passwords, admin credentials, or customer payment data in this repository. Only the Supabase publishable/anon key may be used in browser code, with reviewed RLS policies.

## Seller publishing

Only approved sellers may submit listings, and listings must remain pending moderation until file safety and distribution rights are reviewed. Sellers must own the files or have explicit rights to distribute them.


## Additional community foundation

Apply database migrations in numeric order through `004_player_quotas_tiers_search_chat.sql`. The third migration adds public gamer profiles, a moderated community-chat data model, content reports, Plus creator-reward calculation, and subscription records. It is a backend foundation, not a finished community frontend or live payment integration. See `docs/PRODUCTION_READINESS.md` before launch.

Language rollout requirements and the planned 55-language catalogue are documented in `docs/LOCALIZATION.md`. English is primary and Persian is second; the list is a rollout plan, not 55 completed translations.


## Supabase project connection

The supplied project URL is configured in `config.js`. Copy `config.example.js` if rebuilding the config and add only the project's publishable/anon key from Supabase Project Settings → API. Never use a secret/service_role key in browser code. Keep `config.js` private if you prefer not to publish the public project identifier/key; the key is not a secret, but all access still depends on correctly tested RLS.

## Player tiers and download quota

Migration 004 defines the initial product rules: Player = 2 downloads per UTC day; Plus = 5; King = 15; King of Players = 30. Plus unlocks approved chat fonts and additional profile themes. King and King of Players unlock gamer name tags and chat name effects. The quota counts paid entitlements once per entitlement per UTC day. The trusted `get-download` Edge Function MUST call `bmx_claim_download_quota(entitlement_id)` after verifying the signed-in user and paid order, and MUST refuse to create a signed URL when `allowed=false`. Do not trust a client-side counter. Free-file downloads need their own entitlement path before they are enabled.

The current frontend can authenticate, search the active catalogue, display a quota, and use the General Lobby after configuration and migrations. Real chat sending uses the `bmx_send_chat_message` RPC; Realtime table publication and private-channel authorization must be verified in the Supabase dashboard. Membership purchases are not active until a lawful payment provider and verified webhook create subscription rows. The migration does not itself charge users or issue subscriptions.
