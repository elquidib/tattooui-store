-- Enforce flat 10 DH nationwide delivery, free delivery only for bundle orders,
-- and least-privilege execution for the admin delivery import RPC.

UPDATE public.site_settings SET shipping_fee = 10 WHERE id = true;
ALTER TABLE public.site_settings ALTER COLUMN shipping_fee SET DEFAULT 10;

DO $migration$
DECLARE v_def text; v_old text; v_new text;
BEGIN
  v_def := pg_get_functiondef('public.place_cod_order(text,text,text,text,text,jsonb,text,text,text)'::regprocedure);
  v_old := 'v_shipping numeric := 10;';
  v_new := 'v_shipping numeric := CASE WHEN p_bundle_offer_key IS NOT NULL THEN 0 ELSE 10 END;';
  IF position(v_new in v_def) = 0 THEN
    IF position(v_old in v_def) = 0 THEN RAISE EXCEPTION 'Unexpected place_cod_order shipping declaration'; END IF;
    v_def := replace(v_def, v_old, v_new);
  END IF;
  v_old := 'v_shipping := 10;';
  v_new := 'v_shipping := CASE WHEN p_bundle_offer_key IS NOT NULL THEN 0 ELSE 10 END;';
  IF position(v_new in v_def) = 0 THEN
    IF position(v_old in v_def) = 0 THEN RAISE EXCEPTION 'Unexpected place_cod_order shipping assignment'; END IF;
    v_def := replace(v_def, v_old, v_new);
  END IF;
  EXECUTE v_def;

  IF to_regprocedure('public.staff_edit_order_full(uuid,uuid,text,text,text,text,text,numeric,jsonb)') IS NOT NULL THEN
    v_def := pg_get_functiondef('public.staff_edit_order_full(uuid,uuid,text,text,text,text,text,numeric,jsonb)'::regprocedure);
    v_new := 'select case when v_order.bundle_offer_key is not null then 0 else coalesce(shipping_fee,10) end';
    IF position(v_new in v_def) = 0 THEN
      v_old := 'select case when v_subtotal>=160 then 0 else coalesce(shipping_fee,35) end';
      IF position(v_old in v_def) > 0 THEN
        v_def := replace(v_def, v_old, v_new);
      ELSE
        v_old := 'select case when v_order.bundle_offer_key is not null then 0 else coalesce(shipping_fee,35) end';
        IF position(v_old in v_def) = 0 THEN RAISE EXCEPTION 'Unexpected staff_edit_order_full shipping calculation'; END IF;
        v_def := replace(v_def, v_old, v_new);
      END IF;
    END IF;

    v_new := 'if v_shipping is null then v_shipping:=case when v_order.bundle_offer_key is not null then 0 else 10 end; end if;';
    IF position(v_new in v_def) = 0 THEN
      v_old := 'if v_shipping is null then v_shipping:=case when v_subtotal>=160 then 0 else 35 end; end if;';
      IF position(v_old in v_def) > 0 THEN
        v_def := replace(v_def, v_old, v_new);
      ELSE
        v_old := 'if v_shipping is null then v_shipping:=case when v_order.bundle_offer_key is not null then 0 else 35 end; end if;';
        IF position(v_old in v_def) = 0 THEN RAISE EXCEPTION 'Unexpected staff_edit_order_full fallback'; END IF;
        v_def := replace(v_def, v_old, v_new);
      END IF;
    END IF;
    EXECUTE v_def;
  END IF;

  -- The RPC already checks auth.uid() against the admin profile and the
  -- orders table has admin-only UPDATE RLS. Invoker security preserves that gate.
  IF to_regprocedure('public.admin_import_delivery_results(jsonb)') IS NOT NULL THEN
    EXECUTE 'ALTER FUNCTION public.admin_import_delivery_results(jsonb) SECURITY INVOKER';
  END IF;
END
$migration$;

REVOKE EXECUTE ON FUNCTION public.get_public_bundle_offer(text) FROM authenticated;
GRANT EXECUTE ON FUNCTION public.get_public_bundle_offer(text) TO anon;
