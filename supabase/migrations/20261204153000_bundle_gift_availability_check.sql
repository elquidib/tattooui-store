-- Do not advertise a surprise-gift bundle unless at least one product remains
-- available after a customer selects the required number of tattoos.
CREATE OR REPLACE FUNCTION public.get_public_bundle_offer(p_offer_key text)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_offer jsonb;
BEGIN
  IF p_offer_key IS NULL OR length(p_offer_key) > 64 THEN
    RETURN NULL;
  END IF;

  SELECT jsonb_build_object(
    'id', o.id,
    'offer_key', o.offer_key,
    'title', o.title,
    'subtitle', o.subtitle,
    'required_item_count', o.required_item_count,
    'fixed_price', o.fixed_price,
    'badge', o.badge,
    'gift_mode', o.gift_mode,
    'gift_product', CASE WHEN gift.id IS NULL THEN NULL ELSE jsonb_build_object(
      'id', gift.id,
      'name', gift.name,
      'image_urls', gift.image_urls
    ) END,
    'gift_collection', CASE WHEN gift_collection.id IS NULL THEN NULL ELSE jsonb_build_object(
      'id', gift_collection.id,
      'name', gift_collection.name
    ) END,
    'starts_at', o.starts_at,
    'ends_at', o.ends_at,
    'products', coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'id', p.id,
        'name', p.name,
        'description', p.description,
        'image_urls', p.image_urls,
        'tags', p.tags,
        'stock', p.stock
      ) ORDER BY p.sort_order ASC, p.created_at DESC)
      FROM public.bundle_offer_products op
      JOIN public.products p ON p.id = op.product_id
      WHERE op.offer_id = o.id
        AND op.is_enabled = true
        AND p.status = 'active'
        AND p.stock > 0
    ), '[]'::jsonb)
  )
  INTO v_offer
  FROM public.bundle_offers o
  LEFT JOIN public.products gift ON gift.id = o.gift_product_id
  LEFT JOIN public.collections gift_collection ON gift_collection.id = o.gift_collection_id
  WHERE o.offer_key = p_offer_key
    AND o.is_active = true
    AND (o.starts_at IS NULL OR o.starts_at <= now())
    AND (o.ends_at IS NULL OR o.ends_at > now())
    AND (
      SELECT count(*)
      FROM public.bundle_offer_products eligible_count
      JOIN public.products available_tattoo ON available_tattoo.id = eligible_count.product_id
      WHERE eligible_count.offer_id = o.id
        AND eligible_count.is_enabled = true
        AND available_tattoo.status = 'active'
        AND available_tattoo.stock > 0
    ) >= o.required_item_count
    AND (
      (o.gift_mode = 'specific_product'
        AND gift.status = 'active'
        AND gift.stock > 0
        AND NOT EXISTS (
          SELECT 1 FROM public.bundle_offer_products eligible_gift
          WHERE eligible_gift.offer_id = o.id
            AND eligible_gift.product_id = gift.id
            AND eligible_gift.is_enabled = true
        ))
      OR (
        o.gift_mode IN ('surprise_tattoo','gift_collection')
        AND EXISTS (
          SELECT 1 FROM public.collections gift_pool
          WHERE gift_pool.id = o.gift_collection_id
            AND gift_pool.status = 'active'
        )
        AND (
          SELECT count(*)
          FROM public.products gift_candidate
          WHERE gift_candidate.status = 'active'
            AND gift_candidate.stock > 0
        ) > o.required_item_count
      )
    );

  RETURN v_offer;
END;
$function$;

REVOKE ALL ON FUNCTION public.get_public_bundle_offer(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_public_bundle_offer(text) TO anon, authenticated;
