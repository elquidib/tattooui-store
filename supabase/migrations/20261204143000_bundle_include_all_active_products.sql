-- Make every live, in-stock storefront product selectable in all Build Your Bundle tiers.
-- New products are added automatically when they become active. Gift selection remains separate
-- from the chosen items: one other live, in-stock tattoo is randomly added as the free surprise.

CREATE OR REPLACE FUNCTION public.sync_active_products_to_bundle_offers()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NEW.status = 'active' THEN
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
AFTER INSERT OR UPDATE OF status ON public.products
FOR EACH ROW
EXECUTE FUNCTION public.sync_active_products_to_bundle_offers();

INSERT INTO public.bundle_offer_products (offer_id, product_id, is_enabled)
SELECT o.id, p.id, true
FROM public.bundle_offers o
CROSS JOIN public.products p
WHERE p.status = 'active' AND p.stock > 0
ON CONFLICT (offer_id, product_id) DO UPDATE SET is_enabled = true;


CREATE OR REPLACE FUNCTION public.get_public_bundle_offer(p_offer_key text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
declare
  v_offer jsonb;
begin
  if p_offer_key is null or length(p_offer_key) > 64 then
    return null;
  end if;

  select jsonb_build_object(
    'id', o.id,
    'offer_key', o.offer_key,
    'title', o.title,
    'subtitle', o.subtitle,
    'required_item_count', o.required_item_count,
    'fixed_price', o.fixed_price,
    'badge', o.badge,
    'gift_mode', o.gift_mode,
    'gift_product', case when gift.id is null then null else jsonb_build_object(
      'id', gift.id,
      'name', gift.name,
      'image_urls', gift.image_urls
    ) end,
    'gift_collection', case when gift_collection.id is null then null else jsonb_build_object(
      'id', gift_collection.id,
      'name', gift_collection.name
    ) end,
    'starts_at', o.starts_at,
    'ends_at', o.ends_at,
    'products', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.id,
        'name', p.name,
        'description', p.description,
        'image_urls', p.image_urls,
        'tags', p.tags,
        'stock', p.stock
      ) order by p.sort_order asc, p.created_at desc)
      from public.bundle_offer_products op
      join public.products p on p.id = op.product_id
      where op.offer_id = o.id
        and op.is_enabled = true
        and p.status = 'active'
        and p.stock > 0
    ), '[]'::jsonb)
  )
  into v_offer
  from public.bundle_offers o
  left join public.products gift on gift.id = o.gift_product_id
  left join public.collections gift_collection on gift_collection.id = o.gift_collection_id
  where o.offer_key = p_offer_key
    and o.is_active = true
    and (o.starts_at is null or o.starts_at <= now())
    and (o.ends_at is null or o.ends_at > now())
    and (
      select count(*)
      from public.bundle_offer_products eligible_count
      join public.products available_tattoo on available_tattoo.id = eligible_count.product_id
      where eligible_count.offer_id = o.id
        and eligible_count.is_enabled = true
        and available_tattoo.status = 'active'
        and available_tattoo.stock > 0
    ) >= o.required_item_count
    and (
      (o.gift_mode = 'specific_product'
        and gift.status = 'active'
        and gift.stock > 0
        and not exists (
          select 1 from public.bundle_offer_products eligible_gift
          where eligible_gift.offer_id = o.id
            and eligible_gift.product_id = gift.id
            and eligible_gift.is_enabled = true
        ))
      or (
        o.gift_mode in ('surprise_tattoo','gift_collection')
        and exists (
          select 1 from public.collections gift_pool
          where gift_pool.id = o.gift_collection_id
            and gift_pool.status = 'active'
        )
        and exists (
          select 1 from public.products gift_candidate
          where gift_candidate.status = 'active'
            and gift_candidate.stock > 0
        )
      )
    );

  return v_offer;
end;
$function$;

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
    SELECT count(distinct ((x->>'product_id')::uuid)) FROM jsonb_array_elements(p_items) x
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

    SELECT coalesce(sum((x->>'quantity')::integer),0)
    INTO v_bundle_index
    FROM jsonb_array_elements(p_items) x;

    IF v_bundle_index <> v_bundle_required_count THEN
      RAISE EXCEPTION 'Please select exactly % tattoos in total for this bundle.', v_bundle_required_count;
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
      IF v_bundle_gift_product_id IS NULL
        OR EXISTS (
          SELECT 1 FROM jsonb_array_elements(p_items) x
          WHERE x->>'product_id' = v_bundle_gift_product_id::text
        )
        OR EXISTS (
          SELECT 1 FROM public.bundle_offer_products op
          WHERE op.offer_id = v_bundle_offer_id
            AND op.product_id = v_bundle_gift_product_id
            AND op.is_enabled = true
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
      WHERE p.status = 'active'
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

  -- Bundle promotions always include free delivery, including the 139 DH tier.
  IF p_bundle_offer_key IS NOT NULL OR v_subtotal >= 160 THEN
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

REVOKE ALL ON FUNCTION public.get_public_bundle_offer(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_public_bundle_offer(text) TO anon, authenticated;
REVOKE ALL ON FUNCTION public.place_cod_order(text,text,text,text,text,jsonb,text,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.place_cod_order(text,text,text,text,text,jsonb,text,text,text) TO service_role;

DO $verify$
DECLARE
  v_active integer;
  v_each integer;
BEGIN
  SELECT count(*) INTO v_active FROM public.products WHERE status='active' AND stock>0;
  IF v_active < 7 THEN
    RAISE EXCEPTION 'Not enough active in-stock products for the largest bundle tier: %', v_active;
  END IF;
  SELECT count(*) INTO v_each
  FROM public.bundle_offers o
  WHERE o.offer_key IN ('3','5','7')
    AND (SELECT count(*) FROM public.bundle_offer_products ep JOIN public.products p ON p.id=ep.product_id
         WHERE ep.offer_id=o.id AND ep.is_enabled AND p.status='active' AND p.stock>0) = v_active;
  IF v_each <> 3 THEN
    RAISE EXCEPTION 'Not all active products were enabled for each bundle tier.';
  END IF;
  IF public.get_public_bundle_offer('3') IS NULL
     OR public.get_public_bundle_offer('5') IS NULL
     OR public.get_public_bundle_offer('7') IS NULL THEN
    RAISE EXCEPTION 'Public bundle offer lookup failed after product sync.';
  END IF;
END;
$verify$;
