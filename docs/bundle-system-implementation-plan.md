# Tattooui Build Your Bundle — Audit & Implementation Plan

## Repository
- `elquidib/tattooui-store`, default branch `main`
- Existing storefront is a single-page static HTML app in `index.html`, with hash routes.
- Storefront product catalog, settings, collections, and reviews are fetched from Supabase REST and cached in localStorage.
- Products have stable storefront IDs plus database UUIDs (`dbId`); bundle checkout must submit database UUIDs.
- Existing checkout is the current COD form, protected by Cloudflare Turnstile, submitted to Supabase Edge Function `place-cod-order`, which calls `place_cod_order_with_bundle`.
- Shipping rules are existing storefront rules: delivery fee from settings; free delivery at 160 DH. Keep unchanged.
- Admin is `admin/index.html`; the legacy 2+1 offer manager is injected by `admin/bundle-offer.js`.
- Existing bundle implementation is the legacy same-design Buy 2 Get 1 offer, configurable via `site_settings.bundle_offer_*`, with gift assignment by staff. It must remain intact.

## Important integration constraints
1. Preserve the legacy Buy 2 Get 1 feature and its server-side validation.
2. Keep current checkout, Turnstile, COD, delivery, order confirmation, Meta Purchase tracking, and idempotency flow.
3. Use real active catalog products and their current image URLs, not a duplicated catalog.
4. Bundle pricing must be validated server-side; client values are not trusted.
5. Preserve mobile RTL/Darija UX and existing site settings permissions.

## Planned architecture
- New dedicated bundle route in the storefront SPA, with offer preselection for campaign links and active-offer fallback.
- General offer chooser for non-specific traffic.
- Tattoo selector backed by the live product list, search/category filtering, exact quantity selection, persistent selection state, progress, and clear completion state.
- Bundle metadata and campaign attribution stored with the cart/session and passed to the existing checkout path.
- Admin extension to manage multiple bundle tiers, prices, quantities, badges, popular tier, gifts, and popup controls.
- New additive database migration for bundle configuration and server-side validation/discount/gift handling. No destructive migration and no edits to unrelated projects.
- Popup/banner entry points will be implemented only after the dedicated bundle route and checkout integration are stable; popup rules must be configurable and non-intrusive.

## Phased implementation
1. Dedicated route and offer/tattoo selection UI using real catalog.
2. Checkout/cart integration and server-side price/gift validation.
3. Admin configuration and persistence.
4. Entry-point CTA/banner and optional controlled popup.
5. Analytics and QA, including mobile/refresh/direct-link/invalid-offer tests.

## Testing limitation
This environment can inspect and update the GitHub repository, but it does not have a local clone or working network access for running the storefront build/browser tests. Changes will be isolated on a feature branch and must be reviewed/tested in the deployment environment before merging.
