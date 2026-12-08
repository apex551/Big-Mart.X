# Big Mart.X — Gaming Marketplace

A responsive gaming digital marketplace frontend with a white/green visual system.

## Included in this update
- Buyer / seller intent during preview account creation.
- Seller application and local listing-draft form.
- Customer dashboard entry point and existing secure-download history entry point.
- 30% loyalty-discount preview after 5 order records. The server must independently verify paid orders before applying it.
- USD / EUR / IRR / Toman display selector. USD and EUR conversion uses a public exchange-rate feed; if that feed is blocked, the UI falls back to Toman. Prices are still stored in Toman in the current catalogue.
- Admin management preview. Admin promotion is intentionally disabled in static HTML. The SQL migration includes a protected admin-only promotion function and seller-application review function.
- Supabase SQL foundation for profiles, seller applications, listings, orders, download entitlements, admin promotion and loyalty discount calculation.

## Publish on GitHub Pages
Upload `index.html` to the repository root. The `supabase/` folder is backend setup material and does not run on GitHub Pages.

## Important: preview vs production
The account form and seller listing draft are local-device previews, not real multi-user accounts or uploads. The real system needs Supabase Auth, private Storage, Row Level Security, an Edge Function for seller/admin actions, payment-provider verification and server-generated short-lived download links.

Never put a Supabase `service_role` key, payment secret, admin PIN, bank credentials or customer card details in this public repository. Only use the publishable/anon key in browser code, with strict RLS policies.

## Seller and content policy
Sellers may submit only original files or content they are legally authorized to distribute. A seller upload should remain pending until malware scanning, compatibility checks and rights review are complete.

## Loyalty discount
Default rule in `supabase/migrations/001_marketplace_roles_loyalty.sql`: 30% after 5 successfully paid orders. Admins can adjust the threshold in `bmx_settings`. The checkout Edge Function must recalculate this rule on the server; never trust the discount amount sent by the browser.

## Currency
The current sample catalogue stores base prices in Toman. USD and EUR are display conversions only, using a public rate feed when reachable. Before launch, choose the actual settlement currency and payment provider for the seller's country and customer regions. Exchange-rate conversion does not make a payment gateway available in every country.


### First administrator
Create the owner account in Supabase Auth, then run the one-time bootstrap statement described at the bottom of the SQL migration using the exact Auth user UUID. Thereafter, only an authenticated existing admin can promote another user through the protected RPC. Do not put an admin PIN or password in the HTML file.
