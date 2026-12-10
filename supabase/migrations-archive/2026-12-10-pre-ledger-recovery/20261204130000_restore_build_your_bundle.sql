-- Restore the December 3 Build Your Bundle system without reviving the retired Buy 2 Get 1 promotion.
-- Historical bundle orders and attribution remain untouched.

ALTER TABLE public.bundle_offers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.bundle_offer_products ENABLE ROW LEVEL SECURITY;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.bundle_offers TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.bundle_offer_products TO authenticated;

-- TATTO✦OUI Build Your Bundle: admin-only offer management.
-- Applied only in the isolated preview until all gates pass.
GRANT SELECT, INSERT, UPDATE, DELETE ON public.bundle_offers TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.bundle_offer_products TO authenticated;

DROP POLICY IF EXISTS "admin manage bundle offers" ON public.bundle_offers;
CREATE POLICY "admin manage bundle offers"
ON public.bundle_offers
FOR ALL
TO authenticated
USING (
  EXISTS (
    SELECT 1 FROM public.profiles p
    WHERE p.id = (SELECT auth.uid()) AND p.role = 'admin'
  )
)
WITH CHECK (
  EXISTS (
    SELECT 1 FROM public.profiles p
    WHERE p.id = (SELECT auth.uid()) AND p.role = 'admin'
  )
);

DROP POLICY IF EXISTS "admin manage bundle offer products" ON public.bundle_offer_products;
CREATE POLICY "admin manage bundle offer products"
ON public.bundle_offer_products
FOR ALL
TO authenticated
USING (
  EXISTS (
    SELECT 1 FROM public.profiles p
    WHERE p.id = (SELECT auth.uid()) AND p.role = 'admin'
  )
)
WITH CHECK (
  EXISTS (
    SELECT 1 FROM public.profiles p
    WHERE p.id = (SELECT auth.uid()) AND p.role = 'admin'
  )
);


create or replace function public.get_public_bundle_offer(p_offer_key text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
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
          select 1
          from public.product_collections gift_pc
          join public.products gift_candidate on gift_candidate.id = gift_pc.product_id
          join public.collections gift_pool on gift_pool.id = gift_pc.collection_id
          where gift_pc.collection_id = o.gift_collection_id
            and gift_pool.status = 'active'
            and gift_candidate.status = 'active'
            and gift_candidate.stock > 0
            and not exists (
              select 1 from public.bundle_offer_products eligible_gift
              where eligible_gift.offer_id = o.id
                and eligible_gift.product_id = gift_candidate.id
                and eligible_gift.is_enabled = true
            )
        )
      )
    );

  return v_offer;
end;
$$;

REVOKE ALL ON FUNCTION public.get_public_bundle_offer(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_public_bundle_offer(text) TO anon, authenticated;

REVOKE ALL ON FUNCTION public.place_cod_order(text,text,text,text,text,jsonb,text,text,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.place_cod_order(text,text,text,text,text,jsonb,text,text,text) TO service_role;

DO $restore_check$
DECLARE
  v_ready integer;
BEGIN
  SELECT count(*) INTO v_ready
  FROM public.bundle_offers o
  WHERE o.offer_key IN ('3','5','7')
    AND (
      SELECT count(*)
      FROM public.bundle_offer_products ep
      JOIN public.products p ON p.id = ep.product_id
      WHERE ep.offer_id = o.id
        AND ep.is_enabled
        AND p.status = 'active'
        AND p.stock > 0
    ) >= o.required_item_count
    AND o.gift_mode IN ('surprise_tattoo','gift_collection')
    AND o.gift_collection_id IS NOT NULL
    AND EXISTS (
      SELECT 1
      FROM public.product_collections pc
      JOIN public.products gift ON gift.id = pc.product_id
      JOIN public.collections c ON c.id = pc.collection_id
      WHERE pc.collection_id = o.gift_collection_id
        AND c.status = 'active'
        AND gift.status = 'active'
        AND gift.stock > 0
        AND NOT EXISTS (
          SELECT 1 FROM public.bundle_offer_products ep
          WHERE ep.offer_id = o.id
            AND ep.product_id = gift.id
            AND ep.is_enabled
        )
    );

  IF v_ready <> 3 THEN
    RAISE EXCEPTION 'Bundle restore stopped: expected all three offers to have enough eligible tattoos and an available gift.';
  END IF;
END;
$restore_check$;

UPDATE public.bundle_offers
SET is_active = true, updated_at = now()
WHERE offer_key IN ('3','5','7');

DO $verify_restore$
BEGIN
  IF (SELECT count(*) FROM public.bundle_offers WHERE offer_key IN ('3','5','7') AND is_active) <> 3 THEN
    RAISE EXCEPTION 'Bundle restore verification failed: all three offers are not active.';
  END IF;
  IF public.get_public_bundle_offer('3') IS NULL
     OR public.get_public_bundle_offer('5') IS NULL
     OR public.get_public_bundle_offer('7') IS NULL THEN
    RAISE EXCEPTION 'Bundle restore verification failed: public offer lookup returned no offer.';
  END IF;
END;
$verify_restore$;
