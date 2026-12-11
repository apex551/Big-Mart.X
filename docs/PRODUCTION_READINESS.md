# Big Mart.X — Production readiness

## Current state

This repository is a frontend plus Supabase database foundation. It is **not yet a live transactional marketplace**. GitHub Pages serves static files only; it cannot securely authenticate users by itself, process payments, store private game archives, scan uploads, or authorize downloads.

## Owner accounts (two designated inboxes)

1. Create a Supabase project and enable email confirmation in Authentication settings.
2. Apply migrations in order: `001_marketplace_roles_loyalty.sql`, `002_verified_owner_accounts.sql`, then `003_community_creator_rewards.sql`, then `004_player_quotas_tiers_search_chat.sql`.
3. Create accounts using the two designated owner email addresses and complete inbox verification.
4. In Supabase SQL Editor, add the current owner addresses to the private allow-list:

```sql
insert into bmx_private.owner_email_allowlist(email)
values
  ('apex48300@gmail.com'),
  ('artinbigdelit@gmail.com')
on conflict (email) do nothing;
```

5. If either account was already verified before it was added to the allow-list, run this one-time statement in the Supabase SQL Editor to promote only matching, already-confirmed accounts:

```sql
update public.bmx_profiles p
set role = 'owner'
from auth.users u
join bmx_private.owner_email_allowlist a
  on a.email = lower(trim(u.email))
where p.id = u.id
  and u.email_confirmed_at is not null;
```

Do not expose SQL Editor credentials.

The allow-list is in a private schema and is not readable by browser users. The trigger grants owner only when Supabase confirms the email. User metadata and localStorage cannot grant owner/admin.

## Required before real public launch

- Configure Supabase Auth URL allow-lists, email templates, CAPTCHA/rate limiting, MFA for owners/admins, and secure recovery.
- Create private Storage buckets. Enforce file size/type limits, malware scanning/quarantine, and copyright/authorization review before publication.
- Deploy server-side Edge Functions for seller application review, listing moderation, checkout creation, payment webhook verification, refunds, and short-lived signed downloads.
- Never mark an order paid from browser code. Verify provider signatures and amount/currency/order ID server-side, with idempotency and audit logs.
- Choose a payment provider that legally supports the merchant's actual country and settlement bank. Do not assume a gateway is available based on its API documentation. Do not use a gateway to evade geographic restrictions.
- Set up backups, monitoring, error reporting, rate limits, abuse reporting, privacy/terms/refund/copyright policies, and a support process.
- Deploy the frontend on a host suitable for a commercial storefront and connect the backend. GitHub Pages may be used for a non-transactional preview only; check GitHub's current terms before any commercial use.

## Security boundaries

- Never commit Supabase `service_role`, payment secrets, webhook secrets, SMTP passwords, private signing keys, or owner credentials.
- Browser code may contain only the Supabase publishable/anon key, and only after Row Level Security policies are reviewed.
- Never accept raw card data. Redirect to a supported provider's hosted checkout.
- Downloads are issued only after a trusted server verifies a paid entitlement. Keep objects private and issue short-lived signed URLs.
- Sellers may publish only original files or content they have documented rights to distribute.

## Product behavior planned by the existing schema

- Buyer and seller account intent; seller approval before publishing. Designated verified owners may submit listings without seller approval, but their files still require review.
- Public gamer profiles, public chat lobby, message reporting and human moderation foundations.
- Creator reward foundation: 2 active, rights-confirmed listings earn a configurable 10% discount on a Plus purchase; checkout must calculate it server-side.
- Subscription records for Plus and Elite, readable by their account owner and writable only by trusted server/webhook code.
- Listing moderation before items become public.
- Customer purchase/download history and server-authorized download entitlements.
- Loyalty discount calculation from successful paid orders (default: 30% after 5 paid orders; configurable server-side).
- Owner-managed admin promotion. Owner role is not assignable from the client.

A successful SQL migration does not mean payment, file scanning, authentication configuration, or hosting has been completed. Those integrations must be configured and tested in their real provider accounts before taking customers' money.


## Community and creator reward notes

Migration `003_community_creator_rewards.sql` adds public gamer profiles, a public General Lobby, message reports, subscription records, and the two-approved-listing Plus discount calculation. Migration `004_player_quotas_tiers_search_chat.sql` adds tier quotas, profile cosmetics, chat controls and catalogue search. It does not provide a file upload scanner, payment webhook, AI moderation, or private-message UX. Those require separately deployed services. The current reward defaults to 10% off one Plus checkout after two listings have been approved and are active; it is not a cash payout and must be applied once by the trusted checkout function.

The two owner addresses are included in this private setup guide, not in browser JavaScript. Keep the allow-list private and never publish Supabase dashboard credentials.


## Player tiers, chat and download quota (migration 004)

Initial tier design: Player 2 downloads/day; Plus 5/day with chat font choices and extra profile themes; King 15/day with gamer name tags and chat effects; King of Players 30/day with the top cosmetic set. These are configurable product defaults, not activated purchases. The legacy `elite` plan code maps to the top-tier allowance.

After applying migration 004, copy `config.example.js` to `config.js` and set `SUPABASE_ANON_KEY` to the project's publishable/anon key. Do not put a secret/service_role key in the browser. The supplied URL is already present in `config.js`.

**Mandatory download enforcement:** update/deploy the trusted `get-download` Edge Function so that it authenticates the caller, validates the paid order entitlement, calls `bmx_claim_download_quota(entitlement_id)`, and only then creates a short-lived signed URL when `allowed=true`. The current browser quota display is informational; only the database RPC called by the trusted server is enforcement. Repeated downloads of the same entitlement on the same UTC day are counted once.

**Chat:** the browser uses the `bmx_send_chat_message` RPC, which enforces message length, rate limits and tier-only font/effect options. The `bmx_chat_messages` table is added to the Realtime publication when available. Confirm that Realtime is enabled and private-channel authorization is configured; test with two separate accounts. Add moderation tools, block/mute/report UX and abuse handling before opening a public community.

**Search:** `bmx_search_games` returns only active listings through RLS. Confirm public SELECT policies and test anonymous and signed-in searches.

**Still not live:** payment/subscription checkout, automatic malware scanning, copyright verification, seller file upload and payout settlement. The SQL migrations alone do not provide these services.
