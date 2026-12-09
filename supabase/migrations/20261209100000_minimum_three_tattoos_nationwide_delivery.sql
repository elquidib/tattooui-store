-- TATTO✦OUI: minimum three tattoos and flat 10 DH nationwide delivery.
-- Product prices are deliberately untouched; the admin dashboard remains the
-- single place to manage each tattoo's price.

UPDATE public.site_settings
SET shipping_fee = 10
WHERE id = true;

-- Preserve the current hardened COD function (validation, rate limits,
-- idempotency, inventory locking, discounts and customer updates), while
-- retiring fixed-price bundle checkout and enforcing 3+ tattoo units.
CREATE OR REPLACE FUNCTION public.place_cod_order(p_customer_name text, p_phone text, p_city text, p_address text, p_notes text, p_items jsonb, p_idempotency_key text, p_discount_code text, p_bundle_offer_key text)
 RETURNS TABLE(order_id uuid, order_number bigint, subtotal numeric, discount_amount numeric, shipping numeric, total numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET statement_timeout TO '4s'
AS $function$
DECLARE
  v_customer_id uuid;
  v_order_id uuid;
  v_order_number bigint;
  v_subtotal numeric := 0;
  v_discount_amount numeric := 0;
  v_shipping numeric := 10;
  v_total numeric;
  v_item jsonb;
  v_product_id uuid;
  v_qty integer;
  v_price numeric;
  v_stock integer;
  v_name text;
  v_status text;
  v_digits text;
  v_phone text;
  v_headers json;
  v_ip text;
  v_recent_attempts integer;
  v_existing record;
  v_discount_id uuid;
  v_discount_type text;
  v_discount_value numeric;
  v_discount_min numeric;
  v_discount_max_uses integer;
  v_discount_used_count integer;
  v_discount_starts_at timestamptz;
  v_discount_ends_at timestamptz;
  v_discount_active boolean;
  v_code text;
  v_bundle_offer_id uuid;
  v_bundle_required_count integer;
  v_bundle_price numeric;
  v_bundle_gift_mode text;
  v_bundle_gift_product_id uuid;
  v_bundle_gift_collection_id uuid;
  v_bundle_gift_id uuid;
  v_bundle_gift_name text;
  v_bundle_index integer := 0;
  v_bundle_unit_price numeric;
  v_bundle_line_price numeric;
  v_bundle_remaining numeric;
  v_item_count integer := 0;
BEGIN
  IF coalesce(length(trim(p_idempotency_key)),0) < 20
     OR length(trim(p_idempotency_key)) > 100 THEN
    RAISE EXCEPTION 'Invalid order request. Please try again.';
  END IF;

  SELECT o.id, o.order_number, o.subtotal, o.discount_amount, o.shipping, o.total
  INTO v_existing
  FROM public.orders o
  WHERE o.idempotency_key = trim(p_idempotency_key)
  LIMIT 1;

  IF v_existing.id IS NOT NULL THEN
    RETURN QUERY SELECT v_existing.id, v_existing.order_number,
                         v_existing.subtotal, v_existing.discount_amount,
                         v_existing.shipping, v_existing.total;
    RETURN;
  END IF;

  v_headers := nullif(current_setting('request.headers', true), '')::json;
  v_ip := coalesce(v_headers->>'x-client-ip', v_headers->>'cf-connecting-ip', null);
  IF v_ip IS NOT NULL AND length(trim(v_ip)) BETWEEN 7 AND 64 THEN
    v_ip := trim(v_ip);
    DELETE FROM private.cod_rate_limits
    WHERE ip = v_ip AND request_at < now() - interval '1 hour';

    SELECT count(*) INTO v_recent_attempts
    FROM private.cod_rate_limits
    WHERE ip = v_ip AND request_at >= now() - interval '5 minutes';

    IF v_recent_attempts >= 12 THEN
      RAISE EXCEPTION 'Too many order attempts. Please wait a few minutes and try again.';
    END IF;

    INSERT INTO private.cod_rate_limits(ip) VALUES(v_ip);
  END IF;

  IF coalesce(length(trim(p_customer_name)),0) < 2
     OR length(trim(p_customer_name)) > 120 THEN
    RAISE EXCEPTION 'Please enter your full name.';
  END IF;

  v_digits := regexp_replace(coalesce(p_phone,''),'[^0-9]','','g');

  IF v_digits ~ '^0[67][0-9]{8}$' THEN
    v_phone := v_digits;
  ELSE
    RAISE EXCEPTION 'Please enter a valid Moroccan mobile number starting with 06 or 07 (10 digits).';
  END IF;

  IF coalesce(length(trim(p_city)),0) < 2
     OR length(trim(p_city)) > 80 THEN
    RAISE EXCEPTION 'Please enter your city.';
  END IF;

  IF coalesce(length(trim(p_address)),0) < 2
     OR length(trim(p_address)) > 240 THEN
    RAISE EXCEPTION 'Please enter your area or address.';
  END IF;

  IF jsonb_typeof(p_items) <> 'array'
     OR jsonb_array_length(p_items) = 0
     OR jsonb_array_length(p_items) > 20 THEN
    RAISE EXCEPTION 'Your cart is empty or contains too many items.';
  END IF;

  IF (
    SELECT count(*) FROM jsonb_array_elements(p_items) x
  ) <> (
    SELECT count(distinct ((x->>'product_id')::uuid)) FROM jsonb_array_elements(p_items) x
  ) THEN
    RAISE EXCEPTION 'Invalid cart. Please review your items and try again.';
  END IF;
  IF p_bundle_offer_key IS NOT NULL THEN
    RAISE EXCEPTION 'Fixed bundle offers are no longer available. Select at least 3 tattoos.';
  END IF;

  v_shipping := 10;

  FOR v_item IN
    SELECT x
    FROM jsonb_array_elements(p_items) AS x
    ORDER BY (x->>'product_id')::uuid
  LOOP
    BEGIN
      v_product_id := (v_item->>'product_id')::uuid;
    EXCEPTION WHEN invalid_text_representation THEN
      RAISE EXCEPTION 'Invalid product in cart.';
    END;

    v_qty := (v_item->>'quantity')::integer;
    IF v_qty IS NULL OR v_qty < 1 OR v_qty > 99 THEN
      RAISE EXCEPTION 'Invalid product quantity.';
    END IF;
    v_item_count := v_item_count + v_qty;

    SELECT p.name, p.price, p.stock, p.status
    INTO v_name, v_price, v_stock, v_status
    FROM public.products p WHERE p.id = v_product_id FOR UPDATE;

    IF NOT FOUND OR v_status <> 'active' THEN
      RAISE EXCEPTION 'One of the products is no longer available.';
    END IF;

    IF v_stock < v_qty THEN
      RAISE EXCEPTION 'Not enough stock for %.', v_name;
    END IF;

    v_subtotal := v_subtotal + (v_price * v_qty);
  END LOOP;

  IF v_item_count < 3 THEN
    RAISE EXCEPTION 'Please select at least 3 tattoos before placing your order.';
  END IF;
  v_shipping := 10;

  v_code := upper(trim(coalesce(p_discount_code,'')));

  IF v_code <> '' THEN
    SELECT d.id, d.type, d.value, d.min_order_value, d.max_uses,
           d.used_count, d.starts_at, d.ends_at, d.active
    INTO v_discount_id, v_discount_type, v_discount_value, v_discount_min,
         v_discount_max_uses, v_discount_used_count, v_discount_starts_at,
         v_discount_ends_at, v_discount_active
    FROM public.discounts d
    WHERE upper(d.code) = v_code
    LIMIT 1
    FOR UPDATE;

    IF NOT FOUND OR NOT coalesce(v_discount_active,false) THEN
      RAISE EXCEPTION 'This discount code is not valid.';
    END IF;

    IF v_discount_starts_at IS NOT NULL AND now() < v_discount_starts_at THEN
      RAISE EXCEPTION 'This discount code is not active yet.';
    END IF;

    IF v_discount_ends_at IS NOT NULL AND now() > v_discount_ends_at THEN
      RAISE EXCEPTION 'This discount code has expired.';
    END IF;

    IF v_discount_max_uses IS NOT NULL AND v_discount_used_count >= v_discount_max_uses THEN
      RAISE EXCEPTION 'This discount code has reached its usage limit.';
    END IF;

    IF v_subtotal < coalesce(v_discount_min,0) THEN
      RAISE EXCEPTION 'This discount requires a minimum order of % DH.', v_discount_min;
    END IF;

    IF v_discount_type = 'percentage' THEN
      v_discount_amount := round(v_subtotal * v_discount_value / 100, 2);
    ELSIF v_discount_type = 'fixed' THEN
      v_discount_amount := least(v_discount_value, v_subtotal);
    ELSE
      RAISE EXCEPTION 'This discount code is misconfigured.';
    END IF;

    v_discount_amount := greatest(least(v_discount_amount, v_subtotal),0);

    UPDATE public.discounts
    SET used_count = coalesce(used_count,0) + 1
    WHERE id = v_discount_id;
  END IF;

  v_total := greatest(v_subtotal - v_discount_amount,0) + v_shipping;

  -- Serialize concurrent checkouts for the same customer phone so the
  -- unique customer index cannot turn a legitimate simultaneous checkout
  -- into a transient unique_violation.
  PERFORM pg_advisory_xact_lock(hashtextextended(v_phone, 0));

  SELECT c.id INTO v_customer_id
  FROM public.customers c
  WHERE c.phone_normalized = v_phone
  ORDER BY c.updated_at DESC
  LIMIT 1;

  IF v_customer_id IS NULL THEN
    INSERT INTO public.customers(
      name, phone, phone_normalized, city, address, notes, order_count, total_spent
    )
    VALUES(
      trim(p_customer_name), v_phone, v_phone, trim(p_city),
      trim(p_address), nullif(trim(p_notes),''), 1, v_total
    )
    RETURNING id INTO v_customer_id;
  ELSE
    UPDATE public.customers
    SET name = trim(p_customer_name),
        phone = v_phone,
        phone_normalized = v_phone,
        city = trim(p_city),
        address = trim(p_address),
        notes = coalesce(nullif(trim(p_notes),''), notes),
        order_count = coalesce(order_count,0) + 1,
        total_spent = coalesce(total_spent,0) + v_total,
        updated_at = now()
    WHERE id = v_customer_id;
  END IF;

  INSERT INTO public.orders(
    customer_id, customer_name, phone, city, address, notes,
    subtotal, discount_code, discount_amount, shipping, total,
    payment_method, status, idempotency_key,
    bundle_offer_id, bundle_offer_key, bundle_item_count
  )
  VALUES(
    v_customer_id, trim(p_customer_name), v_phone, trim(p_city),
    trim(p_address), nullif(trim(p_notes),''), v_subtotal,
    nullif(v_code,''), v_discount_amount, v_shipping,
    v_total, 'cod', 'new', trim(p_idempotency_key),
    v_bundle_offer_id, CASE WHEN p_bundle_offer_key IS NULL THEN NULL ELSE trim(p_bundle_offer_key) END,
    v_bundle_required_count
  )
  RETURNING public.orders.id, public.orders.order_number
  INTO v_order_id, v_order_number;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_items) LOOP
    v_product_id := (v_item->>'product_id')::uuid;
    v_qty := (v_item->>'quantity')::integer;

    SELECT p.name, p.price INTO v_name, v_price
    FROM public.products p WHERE p.id = v_product_id;

    IF p_bundle_offer_key IS NOT NULL THEN
      v_bundle_index := v_bundle_index + v_qty;
      IF v_bundle_index < v_bundle_required_count THEN
        v_bundle_line_price := v_bundle_unit_price * v_qty;
      ELSE
        v_bundle_line_price := v_bundle_remaining;
      END IF;
      v_bundle_remaining := v_bundle_remaining - v_bundle_line_price;

      INSERT INTO public.order_items(
        order_id, product_id, product_name, unit_price, quantity, line_total
      )
      VALUES(v_order_id, v_product_id, v_name, v_bundle_line_price / v_qty, v_qty, v_bundle_line_price);
    ELSE
      INSERT INTO public.order_items(
        order_id, product_id, product_name, unit_price, quantity, line_total
      )
      VALUES(v_order_id, v_product_id, v_name, v_price, v_qty, v_price * v_qty);
    END IF;

    UPDATE public.products
    SET stock = stock - v_qty, updated_at = now()
    WHERE id = v_product_id;
  END LOOP;

  IF p_bundle_offer_key IS NOT NULL AND v_bundle_gift_id IS NOT NULL THEN
    INSERT INTO public.order_items(
      order_id, product_id, product_name, unit_price, quantity, line_total,
      is_gift, promotion_code, gift_selected_at
    )
    VALUES(
      v_order_id, v_bundle_gift_id, v_bundle_gift_name, 0, 1, 0,
      true, 'BUNDLE_GIFT', now()
    );

    UPDATE public.products
    SET stock = stock - 1, updated_at = now()
    WHERE id = v_bundle_gift_id;
  END IF;

  RETURN QUERY SELECT v_order_id, v_order_number, v_subtotal,
                       v_discount_amount, v_shipping, v_total;

EXCEPTION
  WHEN unique_violation THEN
    SELECT o.id, o.order_number, o.subtotal, o.discount_amount, o.shipping, o.total
    INTO v_existing
    FROM public.orders o
    WHERE o.idempotency_key = trim(p_idempotency_key)
    LIMIT 1;

    IF v_existing.id IS NOT NULL THEN
      RETURN QUERY SELECT v_existing.id, v_existing.order_number,
                           v_existing.subtotal, v_existing.discount_amount,
                           v_existing.shipping, v_existing.total;
      RETURN;
    END IF;
    RAISE;
END;
$function$;


-- Enforce the flat nationwide delivery amount for any order writer.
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

-- A final database-level guard prevents orders with fewer than three tattoo
-- units, even if a future storefront accidentally bypasses its own checks.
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

REVOKE ALL ON FUNCTION public.tattooui_set_nationwide_shipping() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.tattooui_require_three_tattoos() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.tattooui_set_nationwide_shipping() TO service_role;
GRANT EXECUTE ON FUNCTION public.tattooui_require_three_tattoos() TO service_role;
