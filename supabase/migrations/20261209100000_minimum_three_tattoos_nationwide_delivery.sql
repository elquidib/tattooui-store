-- TATTO✦OUI: minimum three tattoos and flat nationwide delivery.
-- Apply only after the development preview and COD end-to-end tests pass.

-- Persist the agreed nationwide delivery fee for the admin settings display.
UPDATE public.site_settings
SET shipping_fee = 10,
    updated_at = now()
WHERE id = true;

-- Enforce the delivery price at the database boundary. This overrides legacy
-- free-delivery thresholds and any stale storefront/admin configuration.
CREATE OR REPLACE FUNCTION public.tattooui_set_nationwide_shipping()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $function$
BEGIN
  NEW.shipping := 10;
  NEW.total := greatest(coalesce(NEW.subtotal, 0) - coalesce(NEW.discount_amount, 0), 0) + 10;
  RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS tattooui_nationwide_shipping ON public.orders;
CREATE TRIGGER tattooui_nationwide_shipping
BEFORE INSERT ON public.orders
FOR EACH ROW
EXECUTE FUNCTION public.tattooui_set_nationwide_shipping();

-- Validate the final order item rows at transaction commit, after the COD RPC
-- has inserted all lines. Quantities count as tattoo units, including repeats.
CREATE OR REPLACE FUNCTION public.tattooui_require_three_tattoos()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
DECLARE
  v_units integer;
BEGIN
  SELECT coalesce(sum(oi.quantity), 0)::integer
  INTO v_units
  FROM public.order_items oi
  WHERE oi.order_id = NEW.id;

  IF v_units < 3 THEN
    RAISE EXCEPTION 'Please select at least 3 tattoos before placing your order.';
  END IF;

  RETURN NULL;
END;
$function$;

DROP TRIGGER IF EXISTS tattooui_minimum_three_tattoos ON public.orders;
CREATE CONSTRAINT TRIGGER tattooui_minimum_three_tattoos
AFTER INSERT ON public.orders
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW
EXECUTE FUNCTION public.tattooui_require_three_tattoos();

-- The current Edge Function sends the optional legacy bundle argument. Keep
-- that API shape compatible, but retire fixed 3/5/7 pack pricing and delegate
-- ordinary orders to the canonical 8-argument COD function. Database triggers
-- above enforce the minimum and shipping for every new order.
CREATE OR REPLACE FUNCTION public.place_cod_order(
  p_customer_name text,
  p_phone text,
  p_city text,
  p_address text,
  p_notes text,
  p_items jsonb,
  p_idempotency_key text,
  p_discount_code text,
  p_bundle_offer_key text
)
RETURNS TABLE(
  order_id uuid,
  order_number bigint,
  subtotal numeric,
  discount_amount numeric,
  shipping numeric,
  total numeric
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
SET statement_timeout TO '4s'
AS $function$
BEGIN
  IF p_bundle_offer_key IS NOT NULL THEN
    RAISE EXCEPTION 'Fixed bundle offers are no longer available. Select at least 3 tattoos.';
  END IF;

  RETURN QUERY
  SELECT *
  FROM public.place_cod_order(
    p_customer_name,
    p_phone,
    p_city,
    p_address,
    p_notes,
    p_items,
    p_idempotency_key,
    p_discount_code
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.tattooui_set_nationwide_shipping() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.tattooui_require_three_tattoos() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.place_cod_order(text,text,text,text,text,jsonb,text,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.place_cod_order(text,text,text,text,text,jsonb,text,text,text) TO service_role;
