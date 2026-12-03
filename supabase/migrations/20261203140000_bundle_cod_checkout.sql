-- TATTO✦OUI Build Your Bundle: atomic COD processing.
-- Staged in Git only. Do not apply to production until preview and checkout tests pass.

ALTER TABLE public.bundle_offers
  ADD CONSTRAINT bundle_offer_gift_config_check CHECK (
    NOT is_active
    OR gift_mode = 'none'
    OR (gift_mode = 'specific_product' AND gift_product_id IS NOT NULL)
    OR (gift_mode IN ('surprise_tattoo','gift_collection') AND gift_collection_id IS NOT NULL)
  );

ALTER TABLE public.orders
  ADD COLUMN bundle_offer_id uuid REFERENCES public.bundle_offers(id) ON DELETE SET NULL,
  ADD COLUMN bundle_offer_key text,
  ADD COLUMN bundle_item_count integer CHECK (bundle_item_count IS NULL OR bundle_item_count BETWEEN 1 AND 20);
ALTER TABLE public.orders
  ADD CONSTRAINT orders_bundle_attribution_check CHECK (
    (bundle_offer_id IS NULL AND bundle_offer_key IS NULL AND bundle_item_count IS NULL)
    OR (bundle_offer_id IS NOT NULL AND bundle_offer_key IS NOT NULL AND bundle_item_count IS NOT NULL)
  );

CREATE INDEX IF NOT EXISTS orders_bundle_offer_id_idx ON public.orders(bundle_offer_id);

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
  v_shipping numeric := 35;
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
    SELECT count(distinct (x->>'product_id')) FROM jsonb_array_elements(p_items) x
  ) THEN
    RAISE EXCEPTION 'Invalid cart. Please review your items and try again.';
  END IF;
  IF p_bundle_offer_key IS NOT NULL THEN
    IF length(trim(p_bundle_offer_key)) < 1 OR length(trim(p_bundle_offer_key)) > 64 THEN
      RAISE EXCEPTION 'This bundle offer is not valid.';
    END IF;

    IF coalesce(trim(p_discount_code),'') <> '' THEN
      RAISE EXCEPTION 'Discount codes cannot be combined with a bundle offer.';
    END IF;

    SELECT o.id, o.required_item_count, o.fixed_price, o.gift_mode,
           o.gift_product_id, o.gift_collection_id
    INTO v_bundle_offer_id, v_bundle_required_count, v_bundle_price,
         v_bundle_gift_mode, v_bundle_gift_product_id, v_bundle_gift_collection_id
    FROM public.bundle_offers o
    WHERE o.offer_key = trim(p_bundle_offer_key)
      AND o.is_active = true
      AND (o.starts_at IS NULL OR o.starts_at <= now())
      AND (o.ends_at IS NULL OR o.ends_at > now())
    FOR UPDATE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'This bundle offer is no longer available.';
    END IF;

    IF jsonb_array_length(p_items) <> v_bundle_required_count THEN
      RAISE EXCEPTION 'Please select exactly % different tattoos for this bundle.', v_bundle_required_count;
    END IF;

    IF EXISTS (
      SELECT 1
      FROM jsonb_array_elements(p_items) x
      WHERE coalesce(x->>'quantity','') !~ '^[0-9]+
  FROM public.site_settings s WHERE s.id = true;
  v_shipping := greatest(coalesce(v_shipping,35),0);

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

    SELECT p.name, p.price, p.stock, p.status
    INTO v_name, v_price, v_stock, v_status
    FROM public.products p WHERE p.id = v_product_id FOR UPDATE;

    IF NOT FOUND OR v_status <> 'active' THEN
      RAISE EXCEPTION 'One of the products is no longer available.';
    END IF;

    IF v_stock < v_qty THEN
      RAISE EXCEPTION 'Not enough stock for %.', v_name;
    END IF;

    IF p_bundle_offer_key IS NOT NULL AND NOT EXISTS (
      SELECT 1
      FROM public.bundle_offer_products op
      WHERE op.offer_id = v_bundle_offer_id
        AND op.product_id = v_product_id
        AND op.is_enabled = true
    ) THEN
      RAISE EXCEPTION 'One of the selected tattoos is not eligible for this bundle.';
    END IF;

    v_subtotal := v_subtotal + (v_price * v_qty);
  END LOOP;

  IF p_bundle_offer_key IS NOT NULL THEN
    v_subtotal := v_bundle_price;
    v_discount_amount := 0;

    IF v_bundle_gift_mode = 'specific_product' THEN
      IF v_bundle_gift_product_id IS NULL OR EXISTS (
        SELECT 1 FROM jsonb_array_elements(p_items) x
        WHERE x->>'product_id' = v_bundle_gift_product_id::text
      ) THEN
        RAISE EXCEPTION 'The bundle gift is not configured correctly.';
      END IF;

      SELECT p.id, p.name
      INTO v_bundle_gift_id, v_bundle_gift_name
      FROM public.products p
      WHERE p.id = v_bundle_gift_product_id
        AND p.status = 'active'
        AND p.stock > 0
      FOR UPDATE SKIP LOCKED;

      IF NOT FOUND THEN
        RAISE EXCEPTION 'The bundle gift is currently out of stock.';
      END IF;
    ELSIF v_bundle_gift_mode IN ('surprise_tattoo','gift_collection') THEN
      IF v_bundle_gift_collection_id IS NULL THEN
        RAISE EXCEPTION 'The surprise gift collection is not configured.';
      END IF;

      SELECT p.id, p.name
      INTO v_bundle_gift_id, v_bundle_gift_name
      FROM public.products p
      JOIN public.product_collections pc ON pc.product_id = p.id
      JOIN public.collections c ON c.id = pc.collection_id
      WHERE c.id = v_bundle_gift_collection_id
        AND c.status = 'active'
        AND p.status = 'active'
        AND p.stock > 0
        AND NOT EXISTS (
          SELECT 1 FROM jsonb_array_elements(p_items) x
          WHERE x->>'product_id' = p.id::text
        )
      ORDER BY random()
      LIMIT 1
      FOR UPDATE OF p SKIP LOCKED;

      IF NOT FOUND THEN
        RAISE EXCEPTION 'No in-stock surprise gift is available right now.';
      END IF;
    ELSIF v_bundle_gift_mode <> 'none' THEN
      RAISE EXCEPTION 'The bundle gift configuration is invalid.';
    END IF;

    v_bundle_index := 0;
    v_bundle_unit_price := trunc((v_bundle_price / v_bundle_required_count) * 100) / 100;
    v_bundle_remaining := v_bundle_price;
  END IF;

  IF v_subtotal >= 160 THEN
    v_shipping := 0;
  END IF;

  v_code := upper(trim(coalesce(p_discount_code,'')));

  IF p_bundle_offer_key IS NOT NULL AND v_code <> '' THEN
    RAISE EXCEPTION 'Discount codes cannot be combined with a bundle offer.';
  END IF;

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
      v_bundle_index := v_bundle_index + 1;
      IF v_bundle_index < v_bundle_required_count THEN
        v_bundle_line_price := v_bundle_unit_price;
      ELSE
        v_bundle_line_price := v_bundle_remaining;
      END IF;
      v_bundle_remaining := v_bundle_remaining - v_bundle_line_price;

      INSERT INTO public.order_items(
        order_id, product_id, product_name, unit_price, quantity, line_total
      )
      VALUES(v_order_id, v_product_id, v_name, v_bundle_line_price, 1, v_bundle_line_price);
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
$function$

         OR (x->>'quantity')::integer <> 1
    ) THEN
      RAISE EXCEPTION 'A bundle must contain one of each selected tattoo.';
    END IF;
  END IF;

  SELECT coalesce(s.shipping_fee,35) INTO v_shipping
  FROM public.site_settings s WHERE s.id = true;
  v_shipping := greatest(coalesce(v_shipping,35),0);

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

  IF v_subtotal >= 160 THEN
    v_shipping := 0;
  END IF;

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
    payment_method, status, idempotency_key
  )
  VALUES(
    v_customer_id, trim(p_customer_name), v_phone, trim(p_city),
    trim(p_address), nullif(trim(p_notes),''), v_subtotal,
    nullif(v_code,''), v_discount_amount, v_shipping,
    v_total, 'cod', 'new', trim(p_idempotency_key)
  )
  RETURNING public.orders.id, public.orders.order_number
  INTO v_order_id, v_order_number;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_items) LOOP
    v_product_id := (v_item->>'product_id')::uuid;
    v_qty := (v_item->>'quantity')::integer;

    SELECT p.name, p.price INTO v_name, v_price
    FROM public.products p WHERE p.id = v_product_id;

    INSERT INTO public.order_items(
      order_id, product_id, product_name, unit_price, quantity, line_total
    )
    VALUES(v_order_id, v_product_id, v_name, v_price, v_qty, v_price * v_qty);

    UPDATE public.products
    SET stock = stock - v_qty, updated_at = now()
    WHERE id = v_product_id;
  END LOOP;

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
$function$



-- Keep the legacy 8-argument RPC callable for existing clients. It delegates
-- to the single canonical implementation with no bundle offer.
CREATE OR REPLACE FUNCTION public.place_cod_order(
  p_customer_name text, p_phone text, p_city text, p_address text,
  p_notes text, p_items jsonb, p_idempotency_key text, p_discount_code text
)
RETURNS TABLE(order_id uuid, order_number bigint, subtotal numeric, discount_amount numeric, shipping numeric, total numeric)
LANGUAGE sql
SECURITY DEFINER
SET search_path TO ''
SET statement_timeout TO '4s'
AS $wrapper$
  SELECT * FROM public.place_cod_order(
    p_customer_name, p_phone, p_city, p_address, p_notes, p_items,
    p_idempotency_key, p_discount_code, NULL::text
  );
$wrapper$;

REVOKE ALL ON FUNCTION public.place_cod_order(text,text,text,text,text,jsonb,text,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.place_cod_order(text,text,text,text,text,jsonb,text,text,text) TO service_role;
COMMENT ON FUNCTION public.place_cod_order(text,text,text,text,text,jsonb,text,text,text)
  IS 'COD order placement with server-validated optional Build Your Bundle pricing and gift inventory.';


         OR (x->>'quantity')::integer <> 1
    ) THEN
      RAISE EXCEPTION 'A bundle must contain one of each selected tattoo.';
    END IF;
  END IF;

  SELECT coalesce(s.shipping_fee,35) INTO v_shipping
  FROM public.site_settings s WHERE s.id = true;
  v_shipping := greatest(coalesce(v_shipping,35),0);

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

    SELECT p.name, p.price, p.stock, p.status
    INTO v_name, v_price, v_stock, v_status
    FROM public.products p WHERE p.id = v_product_id FOR UPDATE;

    IF NOT FOUND OR v_status <> 'active' THEN
      RAISE EXCEPTION 'One of the products is no longer available.';
    END IF;

    IF v_stock < v_qty THEN
      RAISE EXCEPTION 'Not enough stock for %.', v_name;
    END IF;

    IF p_bundle_offer_key IS NOT NULL AND NOT EXISTS (
      SELECT 1
      FROM public.bundle_offer_products op
      WHERE op.offer_id = v_bundle_offer_id
        AND op.product_id = v_product_id
        AND op.is_enabled = true
    ) THEN
      RAISE EXCEPTION 'One of the selected tattoos is not eligible for this bundle.';
    END IF;

    v_subtotal := v_subtotal + (v_price * v_qty);
  END LOOP;

  IF p_bundle_offer_key IS NOT NULL THEN
    v_subtotal := v_bundle_price;
    v_discount_amount := 0;

    IF v_bundle_gift_mode = 'specific_product' THEN
      IF v_bundle_gift_product_id IS NULL OR EXISTS (
        SELECT 1 FROM jsonb_array_elements(p_items) x
        WHERE x->>'product_id' = v_bundle_gift_product_id::text
      ) THEN
        RAISE EXCEPTION 'The bundle gift is not configured correctly.';
      END IF;

      SELECT p.id, p.name
      INTO v_bundle_gift_id, v_bundle_gift_name
      FROM public.products p
      WHERE p.id = v_bundle_gift_product_id
        AND p.status = 'active'
        AND p.stock > 0
      FOR UPDATE SKIP LOCKED;

      IF NOT FOUND THEN
        RAISE EXCEPTION 'The bundle gift is currently out of stock.';
      END IF;
    ELSIF v_bundle_gift_mode IN ('surprise_tattoo','gift_collection') THEN
      IF v_bundle_gift_collection_id IS NULL THEN
        RAISE EXCEPTION 'The surprise gift collection is not configured.';
      END IF;

      SELECT p.id, p.name
      INTO v_bundle_gift_id, v_bundle_gift_name
      FROM public.products p
      JOIN public.product_collections pc ON pc.product_id = p.id
      JOIN public.collections c ON c.id = pc.collection_id
      WHERE c.id = v_bundle_gift_collection_id
        AND c.status = 'active'
        AND p.status = 'active'
        AND p.stock > 0
        AND NOT EXISTS (
          SELECT 1 FROM jsonb_array_elements(p_items) x
          WHERE x->>'product_id' = p.id::text
        )
      ORDER BY random()
      LIMIT 1
      FOR UPDATE OF p SKIP LOCKED;

      IF NOT FOUND THEN
        RAISE EXCEPTION 'No in-stock surprise gift is available right now.';
      END IF;
    ELSIF v_bundle_gift_mode <> 'none' THEN
      RAISE EXCEPTION 'The bundle gift configuration is invalid.';
    END IF;

    v_bundle_index := 0;
    v_bundle_unit_price := trunc((v_bundle_price / v_bundle_required_count) * 100) / 100;
    v_bundle_remaining := v_bundle_price;
  END IF;

  IF v_subtotal >= 160 THEN
    v_shipping := 0;
  END IF;

  v_code := upper(trim(coalesce(p_discount_code,'')));

  IF p_bundle_offer_key IS NOT NULL AND v_code <> '' THEN
    RAISE EXCEPTION 'Discount codes cannot be combined with a bundle offer.';
  END IF;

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
      v_bundle_index := v_bundle_index + 1;
      IF v_bundle_index < v_bundle_required_count THEN
        v_bundle_line_price := v_bundle_unit_price;
      ELSE
        v_bundle_line_price := v_bundle_remaining;
      END IF;
      v_bundle_remaining := v_bundle_remaining - v_bundle_line_price;

      INSERT INTO public.order_items(
        order_id, product_id, product_name, unit_price, quantity, line_total
      )
      VALUES(v_order_id, v_product_id, v_name, v_bundle_line_price, 1, v_bundle_line_price);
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
$function$

         OR (x->>'quantity')::integer <> 1
    ) THEN
      RAISE EXCEPTION 'A bundle must contain one of each selected tattoo.';
    END IF;
  END IF;

  SELECT coalesce(s.shipping_fee,35) INTO v_shipping
  FROM public.site_settings s WHERE s.id = true;
  v_shipping := greatest(coalesce(v_shipping,35),0);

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

  IF v_subtotal >= 160 THEN
    v_shipping := 0;
  END IF;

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
    payment_method, status, idempotency_key
  )
  VALUES(
    v_customer_id, trim(p_customer_name), v_phone, trim(p_city),
    trim(p_address), nullif(trim(p_notes),''), v_subtotal,
    nullif(v_code,''), v_discount_amount, v_shipping,
    v_total, 'cod', 'new', trim(p_idempotency_key)
  )
  RETURNING public.orders.id, public.orders.order_number
  INTO v_order_id, v_order_number;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_items) LOOP
    v_product_id := (v_item->>'product_id')::uuid;
    v_qty := (v_item->>'quantity')::integer;

    SELECT p.name, p.price INTO v_name, v_price
    FROM public.products p WHERE p.id = v_product_id;

    INSERT INTO public.order_items(
      order_id, product_id, product_name, unit_price, quantity, line_total
    )
    VALUES(v_order_id, v_product_id, v_name, v_price, v_qty, v_price * v_qty);

    UPDATE public.products
    SET stock = stock - v_qty, updated_at = now()
    WHERE id = v_product_id;
  END LOOP;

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
$function$



-- Keep the legacy 8-argument RPC callable for existing clients. It delegates
-- to the single canonical implementation with no bundle offer.
CREATE OR REPLACE FUNCTION public.place_cod_order(
  p_customer_name text, p_phone text, p_city text, p_address text,
  p_notes text, p_items jsonb, p_idempotency_key text, p_discount_code text
)
RETURNS TABLE(order_id uuid, order_number bigint, subtotal numeric, discount_amount numeric, shipping numeric, total numeric)
LANGUAGE sql
SECURITY DEFINER
SET search_path TO ''
SET statement_timeout TO '4s'
AS $wrapper$
  SELECT * FROM public.place_cod_order(
    p_customer_name, p_phone, p_city, p_address, p_notes, p_items,
    p_idempotency_key, p_discount_code, NULL::text
  );
$wrapper$;

REVOKE ALL ON FUNCTION public.place_cod_order(text,text,text,text,text,jsonb,text,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.place_cod_order(text,text,text,text,text,jsonb,text,text,text) TO service_role;
COMMENT ON FUNCTION public.place_cod_order(text,text,text,text,text,jsonb,text,text,text)
  IS 'COD order placement with server-validated optional Build Your Bundle pricing and gift inventory.';

