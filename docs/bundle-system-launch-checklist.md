# Build Your Bundle — Launch Checklist

## Campaign links
Direct 5-tattoo offer (paid Instagram):
`https://tattooui.com/bundle?offer=5&utm_source=instagram&utm_medium=paid_social&utm_campaign=build_bundle&utm_content=creative_01`

General bundle link (Instagram bio):
`https://tattooui.com/bundle?utm_source=instagram&utm_medium=organic&utm_campaign=bio`

WhatsApp:
`https://tattooui.com/bundle?utm_source=whatsapp&utm_medium=organic&utm_campaign=whatsapp_promo`

The `/bundle` path is rewritten to the storefront app by Cloudflare Pages `_redirects`. The app converts the URL query into its bundle route.

## Before launch
- [ ] Merge the feature branch only after review.
- [ ] Apply migration `20261201090000_build_bundle_system.sql`.
- [ ] Apply migration `20261201091000_bundle_analytics.sql`.\n- [ ] Apply follow-up migration `20261201100000_build_bundle_system_fixes.sql` (if it is not already applied).
- [ ] Confirm the public role can read only the `bundle_system_config` column from `site_settings`.
- [ ] Confirm RLS is enabled on `bundle_events`; anonymous inserts are limited by the insert policy and no public SELECT is granted.
- [ ] Confirm the new bundle order RPC is executable only by `service_role`.
- [ ] Deploy the storefront and Edge Function code.
- [ ] In Admin → Store settings, create/edit/remove offer tiers and configure popup behavior. Keep the popup disabled initially if you want to test direct campaign traffic first.

## QA
- [ ] Open `/bundle?offer=5` on mobile and desktop; confirm 5 tattoos are preselected as the offer quantity (the offer, not tattoos, is preselected).
- [ ] General `/bundle` link shows all enabled offers.
- [ ] Invalid/disabled offer falls back to enabled offers.
- [ ] Select and deselect products; progress updates; Continue remains disabled until exact quantity.
- [ ] Search/category filter preserves selections.
- [ ] Upgrade messaging uses configured price difference and preserves selected designs.
- [ ] Existing bundle in cart can be edited from checkout without duplicate products.
- [ ] Checkout shows bundle-priced lines, gift, and editable bundle CTA; bundle item quantity/removal controls are disabled.
- [ ] COD order server validation rejects wrong offer ID, quantity, duplicates, unavailable products, invalid price, and discount-code combinations.
- [ ] Shipping is recalculated from the discounted subtotal using existing 160 DH free-delivery threshold.
- [ ] Gift placeholder appears in the order and is assignable by staff through the existing gift workflow.
- [ ] Refresh and back navigation preserve bundle state.
- [ ] Popup is suppressed on bundle and checkout routes and respects configured session/visitor frequency.
- [ ] Analytics funnel events appear in Admin for the last 30 days.
- [ ] Existing Buy 2 Get 1 offer and ordinary checkout still work.

## Environment limitation
The GitHub branch has been updated, but this workspace cannot clone the repository for local browser/build tests, and the Supabase connector is not authenticated. The database migrations and Edge Function changes therefore have not been applied to production, and the live website has not been changed by this work.
