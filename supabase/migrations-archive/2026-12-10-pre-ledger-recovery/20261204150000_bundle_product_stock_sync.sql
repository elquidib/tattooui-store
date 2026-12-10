-- Keep active, in-stock products selectable in every bundle tier when stock changes.
-- Existing disabled offer-product rows remain disabled so per-offer admin choices are respected.

CREATE OR REPLACE FUNCTION public.sync_active_products_to_bundle_offers()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NEW.status = 'active' AND NEW.stock > 0 THEN
    INSERT INTO public.bundle_offer_products (offer_id, product_id, is_enabled)
    SELECT o.id, NEW.id, true
    FROM public.bundle_offers o
    ON CONFLICT (offer_id, product_id) DO NOTHING;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS sync_active_products_to_bundle_offers ON public.products;
CREATE TRIGGER sync_active_products_to_bundle_offers
AFTER INSERT OR UPDATE OF status, stock ON public.products
FOR EACH ROW
EXECUTE FUNCTION public.sync_active_products_to_bundle_offers();

REVOKE ALL ON FUNCTION public.sync_active_products_to_bundle_offers() FROM PUBLIC, anon, authenticated;
