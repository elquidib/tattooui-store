-- Build Your Bundle: additive configuration + server-authoritative order validation.
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS bundle_utm_source text,
  ADD COLUMN IF NOT EXISTS bundle_utm_medium text,
  ADD COLUMN IF NOT EXISTS bundle_utm_campaign text,
  ADD COLUMN IF NOT EXISTS bundle_utm_content text,
  ADD COLUMN IF NOT EXISTS bundle_utm_term text;

ALTER TABLE public.site_settings
  ADD COLUMN IF NOT EXISTS bundle_system_config jsonb NOT NULL DEFAULT
  '{"offers":[{"id":"3","quantity":3,"price":139,"enabled":true,"name":"3 تاتو","description":"اختار 3 تصاميم على ذوقك","badge":"","popular":false,"gift":{"enabled":true,"type":"surprise","text":"هدية مفاجأة مجانية"}},{"id":"5","quantity":5,"price":159,"enabled":true,"name":"5 تاتو","description":"اختار 5 تصاميم على ذوقك","badge":"الأكثر طلباً · أفضل قيمة","popular":true,"gift":{"enabled":true,"type":"surprise","text":"هدية مفاجأة مجانية"}},{"id":"7","quantity":7,"price":199,"enabled":true,"name":"7 تاتو","description":"اختار 7 تصاميم على ذوقك","badge":"","popular":false,"gift":{"enabled":true,"type":"surprise","text":"هدية مفاجأة مجانية"}}],"popup":{"enabled":false,"delay":7000,"frequency":"session"}}'::jsonb;

GRANT SELECT (bundle_system_config) ON public.site_settings TO anon, authenticated;

CREATE OR REPLACE FUNCTION public.place_cod_order_with_bundle_builder(
  p_customer_name text,
  p_phone text,
  p_city text,
  p_address text,
  p_notes text,
  p_items jsonb,
  p_idempotency_key text,
  p_discount_code text,
  p_attribution jsonb
)
RETURNS TABLE(order_id uuid, order_number bigint, subtotal numeric, discount_amount numeric, shipping numeric, total numeric)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
SET statement_timeout TO '8s'
AS $function$
DECLARE
  v_existing record;
  v_result record;
  v_config jsonb;
  v_offer jsonb;
  v_group text;
  v_offer_id text;
  v_quantity integer;
  v_price numeric;
  v_gift_enabled boolean;
  v_gift_text text;
  v_count integer;
  v_regular_total numeric;
  v_discount numeric;
  v_temp_code text;
  v_bad_count integer;
  v_shipping numeric;
BEGIN
  SELECT o.id,o.order_number,o.subtotal,o.discount_amount,o.shipping,o.total
  INTO v_existing
  FROM public.orders o
  WHERE o.idempotency_key=trim(p_idempotency_key)
  LIMIT 1;
  IF v_existing.id IS NOT NULL THEN
    RETURN QUERY SELECT v_existing.id,v_existing.order_number,v_existing.subtotal,
      v_existing.discount_amount,v_existing.shipping,v_existing.total;
    RETURN;
  END IF;

  IF jsonb_typeof(p_items)<>'array' OR jsonb_array_length(p_items)=0 THEN
    RAISE EXCEPTION 'Invalid order items.';
  END IF;

  SELECT count(*),min(x->>'bundle_group_id'),min(x->>'bundle_offer_id')
  INTO v_count,v_group,v_offer_id
  FROM jsonb_array_elements(p_items) x
  WHERE coalesce(x->>'bundle_group_id','')<>'';

  IF v_count=0 THEN
    RETURN QUERY SELECT * FROM public.place_cod_order_with_bundle(
      p_customer_name,p_phone,p_city,p_address,p_notes,p_items,p_idempotency_key,p_discount_code
    );
    RETURN;
  END IF;

  IF v_count>20 OR v_group IS NULL OR v_offer_id IS NULL THEN
    RAISE EXCEPTION 'Invalid bundle.';
  END IF;
  IF coalesce(trim(p_discount_code),'')<>'' THEN
    RAISE EXCEPTION 'Bundle offers cannot be combined with another discount code.';
  END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_items) x WHERE coalesce((x->>'bundle_offer')::boolean,false)) THEN
    RAISE EXCEPTION 'Build Your Bundle cannot be combined with the legacy 2 + 1 offer.';
  END IF;
  IF EXISTS(
    SELECT 1 FROM jsonb_array_elements(p_items) x
    WHERE coalesce(x->>'bundle_group_id','')<>'' AND
      (x->>'bundle_group_id')<>v_group
  ) THEN
    RAISE EXCEPTION 'Only one Build Your Bundle group is allowed per order.';
  END IF;
  IF EXISTS(
    SELECT 1 FROM jsonb_array_elements(p_items) x
    WHERE coalesce(x->>'bundle_group_id','')<>'' AND
      (x->>'bundle_offer_id')<>v_offer_id
  ) THEN
    RAISE EXCEPTION 'Bundle offer mismatch.';
  END IF;
  IF EXISTS(
    SELECT 1 FROM jsonb_array_elements(p_items) x
    WHERE coalesce(x->>'bundle_group_id','')<>'' AND
      coalesce((x->>'quantity')::integer,0)<>1
  ) THEN
    RAISE EXCEPTION 'Each selected bundle tattoo must have quantity one.';
  END IF;

  SELECT s.bundle_system_config INTO v_config
  FROM public.site_settings s WHERE s.id=true FOR SHARE;
  SELECT value INTO v_offer
  FROM jsonb_array_elements(coalesce(v_config->'offers','[]'::jsonb)) AS offers(value)
  WHERE value->>'id'=v_offer_id AND coalesce((value->>'enabled')::boolean,false)
  LIMIT 1;
  IF v_offer IS NULL THEN RAISE EXCEPTION 'This bundle offer is unavailable.'; END IF;

  v_quantity:=coalesce((v_offer->>'quantity')::integer,0);
  v_price:=coalesce((v_offer->>'price')::numeric,0);
  v_gift_enabled:=coalesce((v_offer->'gift'->>'enabled')::boolean,false);
  v_gift_text:=coalesce(nullif(v_offer->'gift'->>'text',''),'هدية مجانية');

  IF v_quantity<1 OR v_quantity>20 OR v_price<=0 THEN
    RAISE EXCEPTION 'Invalid bundle configuration.';
  END IF;
  IF v_count<>v_quantity THEN
    RAISE EXCEPTION 'The selected tattoo count does not match this bundle.';
  END IF;
  IF (
    SELECT count(DISTINCT x->>'product_id')
    FROM jsonb_array_elements(p_items) x
    WHERE coalesce(x->>'bundle_group_id','')=v_group
  )<>v_quantity THEN
    RAISE EXCEPTION 'Bundle tattoos must be unique.';
  END IF;

  SELECT coalesce(sum(p.price),0),count(*)
  INTO v_regular_total,v_bad_count
  FROM jsonb_array_elements(p_items) x
  JOIN public.products p ON p.id=(x->>'product_id')::uuid
  WHERE coalesce(x->>'bundle_group_id','')=v_group
    AND p.status='active' AND p.stock>=1;
  IF v_bad_count<>v_quantity THEN
    RAISE EXCEPTION 'One or more selected tattoos are unavailable.';
  END IF;
  v_discount:=greatest(v_regular_total-v_price,0);
  IF v_discount>0 THEN
    v_temp_code:='BNDL'||upper(replace(gen_random_uuid()::text,'-',''));
    INSERT INTO public.discounts(code,type,value,min_order_value,max_uses,used_count,starts_at,ends_at,active)
    VALUES(v_temp_code,'fixed',v_discount,0,1,0,now()-interval '1 minute',now()+interval '5 minutes',true);
  ELSE
    v_temp_code:=NULL;
  END IF;

  IF v_temp_code IS NULL THEN
    SELECT * INTO v_result FROM public.place_cod_order(
      p_customer_name,p_phone,p_city,p_address,p_notes,p_items,p_idempotency_key,NULL
    );
  ELSE
    SELECT * INTO v_result FROM public.place_cod_order(
      p_customer_name,p_phone,p_city,p_address,p_notes,p_items,p_idempotency_key,v_temp_code
    );
  END IF;

  -- Re-price bundle tattoo lines proportionally to the configured bundle price.
  WITH bundle_lines AS (
    SELECT oi.id,oi.product_id,p.price,
      row_number() over(order by p.name,oi.product_id) AS rn,
      count(*) over() AS line_count,
      sum(p.price) over() AS regular_total
    FROM public.order_items oi
    JOIN public.products p ON p.id=oi.product_id
    WHERE oi.order_id=v_result.order_id
      AND coalesce(oi.is_gift,false)=false
      AND oi.product_id IN (
        SELECT (x->>'product_id')::uuid
        FROM jsonb_array_elements(p_items) x
        WHERE coalesce(x->>'bundle_group_id','')=v_group
      )
  ),
  shares AS (
    SELECT id,
      CASE WHEN rn=line_count THEN
        v_price-coalesce(sum(round(v_price*price/regular_total,2)) over(order by rn rows between unbounded preceding and 1 preceding),0)
      ELSE round(v_price*price/regular_total,2) END AS line_price
    FROM bundle_lines
  )
  UPDATE public.order_items oi
  SET unit_price=s.line_price,line_total=s.line_price,promotion_code='BUILD_BUNDLE'
  FROM shares s WHERE oi.id=s.id;

  UPDATE public.orders SET discount_code='BUILD_BUNDLE',
    bundle_utm_source=nullif(left(coalesce(p_attribution->>'utm_source',''),100),''),
    bundle_utm_medium=nullif(left(coalesce(p_attribution->>'utm_medium',''),100),''),
    bundle_utm_campaign=nullif(left(coalesce(p_attribution->>'utm_campaign',''),100),''),
    bundle_utm_content=nullif(left(coalesce(p_attribution->>'utm_content',''),100),''),
    bundle_utm_term=nullif(left(coalesce(p_attribution->>'utm_term',''),100),''),
    updated_at=now()
  WHERE id=v_result.order_id;

  SELECT coalesce(s.shipping_fee,20) INTO v_shipping FROM public.site_settings s WHERE s.id=true;
  v_shipping:=greatest(coalesce(v_shipping,20),0);
  UPDATE public.orders o SET
    subtotal=(SELECT coalesce(sum(oi.line_total),0) FROM public.order_items oi WHERE oi.order_id=o.id),
    discount_amount=0,
    updated_at=now()
  WHERE o.id=v_result.order_id;
  SELECT o.subtotal INTO v_regular_total FROM public.orders o WHERE o.id=v_result.order_id;
  IF coalesce(v_regular_total,0)>=160 THEN v_shipping:=0; END IF;
  UPDATE public.orders SET shipping=v_shipping,total=coalesce(subtotal,0)+v_shipping,updated_at=now() WHERE id=v_result.order_id;
  SELECT o.id,o.order_number,o.subtotal,o.discount_amount,o.shipping,o.total INTO v_result FROM public.orders o WHERE o.id=v_result.order_id;

  IF v_gift_enabled THEN
    INSERT INTO public.order_items(order_id,product_id,product_name,unit_price,quantity,line_total,is_gift,promotion_code)
    VALUES(v_result.order_id,NULL,'هدية مجانية — '||v_gift_text,0,1,0,true,'BUILD_BUNDLE')
    ON CONFLICT (order_id) WHERE is_gift=true DO NOTHING;
  END IF;

  DELETE FROM public.discounts WHERE code=v_temp_code;
  RETURN QUERY SELECT v_result.order_id,v_result.order_number,v_result.subtotal,
    v_result.discount_amount,v_result.shipping,v_result.total;
END;
$function$;

REVOKE ALL ON FUNCTION public.place_cod_order_with_bundle_builder(text,text,text,text,text,jsonb,text,text,jsonb)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.place_cod_order_with_bundle_builder(text,text,text,text,text,jsonb,text,text,jsonb)
  TO service_role;
