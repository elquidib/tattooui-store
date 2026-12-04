# TATTO✦OUI — Retired Build Your Bundle implementation plan

> **RETIRED — 4 December 2026.** This is historical implementation documentation only. Build Your Bundle is not part of the live storefront, must not be re-enabled, and must not be deployed. The production database retains legacy records only for historical order readability.


## Safety boundary

- This work lives only on the `bundle-development` Git branch.
- Do not change the production branch, production Supabase project, live Cloudflare deployment, WIDA, or BLINGOK.
- No paid Supabase branch or new paid service is part of this implementation.
- Database changes are migration files only until separately reviewed and explicitly approved for production.
- Do not place real customer orders during testing.

## Verified current architecture

- Storefront: one large Vanilla JS/HTML/CSS application in `index.html`.
- Navigation: hash-based SPA routes; existing product route is `#/product/:id`, checkout is `#/checkout`.
- Cart: normal cart persists under `tattooui-cart` in localStorage.
- Products: loaded from the existing Supabase `products` catalog; products have stable database UUIDs and frontend identifiers.
- Existing checkout: Turnstile, Moroccan phone validation, idempotency, and `place-cod-order` Edge Function calling the current COD RPC.
- Existing COD RPC calculates normal product prices and handles stock/order writes. It must not be bypassed or replaced.
- Current delivery configuration observed in production: 35 DH; free delivery at 160 DH.
- Product groupings are represented through existing tags/collections, not a dedicated product-category column.

## Agreed offer configuration

- Offer key `3`: 3 tattoos for 139 DH.
- Offer key `5`: 5 tattoos for 159 DH, badge `Most Popular · Best Value`.
- Offer key `7`: 7 tattoos for 199 DH.
- Each offer includes a free gift. Gift mode and the specific product/collection are configurable; no gift inventory or eligible tattoo list is guessed or seeded.
- All three offers are seeded with `is_active=false`. They must remain disabled until eligible products and gift inventory are configured, admin controls exist, and the COD journey passes preview tests.

## Product behavior

A customer opens a campaign URL such as `/bundle?offer=5`, sees the active offer loaded from database configuration, and chooses exactly the configured number of distinct eligible active tattoo products. The bundle selection is separate from the ordinary cart and survives refresh. The offer price and gift are displayed from the same server-owned offer configuration that checkout validates.

The customer then uses the existing COD checkout experience. The server must independently validate the offer, eligibility, distinct product IDs, exact selection count, product status, stock, configured fixed price, gift assignment, shipping, and idempotency. The browser must never be trusted to supply the bundle price.

## Data model proposal

Use additive tables in a new migration (do not revive retired migrations blindly):

- `bundle_offers`: stable offer key, title/description, required item count, fixed price in integer MAD cents or whole MAD according to the existing order money convention, active flag, start/end timestamps, optional gift product, display order, timestamps.
- `bundle_offer_products`: offer ID + product UUID, unique pair, enabled flag, timestamps.
- Order attribution: add nullable offer ID / offer key and validated selected product IDs to the existing order model only after checking the exact production schema and admin order rendering.
- Keep product information normalized to the existing catalog. Do not duplicate product prices or product names as authoritative values.

Enable RLS on new tables. Do not grant direct anonymous writes. Public offer reads should be exposed through a narrowly scoped read-only database function or safe RLS policy. Admin writes must use the existing verified admin authorization pattern. The final COD operation must be atomic and must reuse the existing stock-locking/order-creation logic.

## Routing and persistence

- Preserve the existing hash router.
- Add a URL adapter that translates the external `/bundle?offer=...` URL into an internal bundle route without breaking existing hash routes or query parameters.
- Add a Cloudflare Pages rewrite only if the current deployment's routing behavior requires it; verify against Cloudflare preview before changing production.
- Store the bundle draft under its own versioned localStorage key, never inside `tattooui-cart`.
- On restore, reconcile selected IDs against current active eligible products and enforce the configured maximum.

## Delivery gates

### Gate 0 — isolated foundation
- Development Git branch exists.
- No paid database branch.
- Production code/database/deployment unchanged.

### Gate 1 — offer landing page
- Additive offer schema and safe read path.
- Direct campaign URL works on refresh and on mobile.
- Offer details are database-driven.
- No checkout behavior changes.

### Gate 2 — selection
- Eligible active tattoos only.
- Exactly N distinct selections.
- Clear progress, deselect, loading, empty, and error states.
- Draft survives refresh and is isolated from the normal cart.
- Mobile widths: 320, 360, 375, 390, 414, 430 px.

### Gate 3 — secure COD
- Extend the existing COD function/RPC rather than creating a parallel checkout.
- Server recalculates fixed bundle price and delivery.
- Server validates every selected item and stock under transaction locks.
- Idempotency prevents duplicate orders.
- Gift is represented clearly in admin and order records.
- Rejected/expired/inactive offers fail safely without creating partial orders.

### Gate 4 — admin
- Existing admin controls offer activation, dates, item count, price, gift, and eligible products.
- No direct client-side privilege escalation.
- Admin order detail clearly shows the bundle and selected designs.

### Gate 5 — campaign polish
- Add optional popup only after core flow works.
- Add campaign attribution and analytics only after privacy-safe event definitions.
- No animations or extra features that delay the core launch.

## Required tests before production

1. Direct `/bundle?offer=...` open and hard refresh.
2. Unknown, inactive, not-yet-started, and expired offer.
3. Exactly N distinct valid products accepted.
4. N-1, N+1, duplicate IDs, ineligible products, inactive products rejected.
5. Out-of-stock and stock-race cases rejected atomically.
6. Tampered browser price ignored; server offer price wins.
7. Refresh restores the draft; normal cart remains unchanged.
8. COD submission creates exactly one order with correct bundle attribution, price, shipping, gift, and item rows.
9. Existing normal COD order still passes regression tests.
10. Admin can view and manage offer/order; non-admin cannot.
11. Preview build and browser checks pass on mobile and desktop.

## Current status

- [x] `bundle-development` Git branch created from the current `main` state.
- [x] No-cost workflow selected; no Supabase branch created.
- [x] Gate 1 storefront route, offer landing page, safe public-read migration, and Cloudflare Pages rewrite staged on the development branch.
- [x] Gate 2 distinct product selection, exact-count limit, responsive selection grid, and offer-specific local draft persistence staged on the development branch.
- [ ] Gate 1/2 runtime verification against a configured offer in an isolated environment (the migrations are not applied to production; the seeded development offers remain disabled).
- [x] Gate 3 secure COD implementation staged: the canonical RPC validates offer status/window, exact distinct eligible products, stock under row locks, fixed server-side price, shipping threshold, gift inventory, and idempotency; order attribution and gift line items are recorded. The legacy 8-argument COD RPC remains as a wrapper for normal checkout.
- [x] Edge Function passes the optional offer key through the existing Turnstile-protected COD endpoint; bundle checkout revalidates the active offer and selected products before checkout.
- [ ] Gate 3 live preview verification and production release (no production migration or Edge Function deployment has occurred).
- [x] Gate 4 admin offer editor, admin-only RLS, bundle attribution in order details, and free-gift labels on shipping labels staged on the development branch.
- [ ] Gate 4 live admin preview verification.
- [ ] Gate 5 and release verification.

Current implementation note: Gates 1–4 are staged on `bundle-development`. GitHub Actions checks storefront/admin JavaScript and applies all three migrations to a disposable PostgreSQL 17 database, then tests public offer reads, RLS, all three fixed prices and rounding, shipping, stock deductions, gift selection, idempotency, and legacy COD compatibility. Campaign UTM parameters are preserved and bundle checkout cannot overwrite the normal cart. Production Supabase and the live Edge Function remain unchanged; the development offers are disabled by default. Cloudflare preview and real browser/device testing remain outstanding. This file is an implementation contract, not evidence that any feature is live.