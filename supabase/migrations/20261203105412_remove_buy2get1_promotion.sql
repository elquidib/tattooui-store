-- Remove the retired Buy 2 Get 1 promotion implementation.
-- Historical order_items columns and rows are intentionally retained so old orders remain readable.
DROP FUNCTION IF EXISTS public.place_cod_order_with_bundle_builder(text,text,text,text,text,jsonb,text,text,jsonb);
DROP FUNCTION IF EXISTS public.place_cod_order_with_bundle(text,text,text,text,text,jsonb,text,text);
DROP FUNCTION IF EXISTS public.assign_order_gift(uuid,uuid);
DROP FUNCTION IF EXISTS public.track_bundle_event(jsonb);
DROP VIEW IF EXISTS public.storefront_bundle_offer;
DROP TABLE IF EXISTS public.bundle_events;
ALTER TABLE public.site_settings
  DROP COLUMN IF EXISTS bundle_offer_enabled,
  DROP COLUMN IF EXISTS bundle_offer_price,
  DROP COLUMN IF EXISTS bundle_offer_product_ids,
  DROP COLUMN IF EXISTS bundle_system_config;
ALTER TABLE public.orders
  DROP COLUMN IF EXISTS bundle_utm_source,
  DROP COLUMN IF EXISTS bundle_utm_medium,
  DROP COLUMN IF EXISTS bundle_utm_campaign,
  DROP COLUMN IF EXISTS bundle_utm_content,
  DROP COLUMN IF EXISTS bundle_utm_term;
DROP INDEX IF EXISTS public.order_items_one_gift_per_order_uidx;
