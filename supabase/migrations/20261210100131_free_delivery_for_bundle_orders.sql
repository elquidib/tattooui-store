-- Reconcile the production-recorded free_delivery_for_bundle_orders migration.
-- Bundle orders receive free delivery; normal COD orders remain 10 DH nationwide.
-- This is idempotent and is followed by the broader delivery/security migration.

DO $migration$
DECLARE
  v_def text;
  v_old text;
  v_new text;
BEGIN
  v_def := pg_get_functiondef(
    'public.place_cod_order(text,text,text,text,text,jsonb,text,text,text)'::regprocedure
  );

  v_new := 'v_shipping numeric := CASE WHEN p_bundle_offer_key IS NOT NULL THEN 0 ELSE 10 END;';
  IF position(v_new in v_def) = 0 THEN
    v_old := 'v_shipping numeric := 10;';
    IF position(v_old in v_def) = 0 THEN
      RAISE EXCEPTION 'Unexpected place_cod_order shipping declaration';
    END IF;
    v_def := replace(v_def, v_old, v_new);
  END IF;

  v_new := 'v_shipping := CASE WHEN p_bundle_offer_key IS NOT NULL THEN 0 ELSE 10 END;';
  IF position(v_new in v_def) = 0 THEN
    v_old := 'v_shipping := 10;';
    IF position(v_old in v_def) = 0 THEN
      RAISE EXCEPTION 'Unexpected place_cod_order shipping assignment';
    END IF;
    v_def := replace(v_def, v_old, v_new);
  END IF;
  EXECUTE v_def;

  IF to_regprocedure(
    'public.staff_edit_order_full(uuid,uuid,text,text,text,text,text,numeric,jsonb)'
  ) IS NOT NULL THEN
    v_def := pg_get_functiondef(
      'public.staff_edit_order_full(uuid,uuid,text,text,text,text,text,numeric,jsonb)'::regprocedure
    );

    v_new := 'select case when v_order.bundle_offer_key is not null then 0 else coalesce(shipping_fee,10) end';
    IF position(v_new in v_def) = 0 THEN
      v_old := 'select case when v_subtotal>=160 then 0 else coalesce(shipping_fee,35) end';
      IF position(v_old in v_def) = 0 THEN
        v_old := 'select case when v_order.bundle_offer_key is not null then 0 else coalesce(shipping_fee,35) end';
      END IF;
      IF position(v_old in v_def) = 0 THEN
        RAISE EXCEPTION 'Unexpected staff_edit_order_full shipping calculation';
      END IF;
      v_def := replace(v_def, v_old, v_new);
    END IF;

    v_new := 'if v_shipping is null then v_shipping:=case when v_order.bundle_offer_key is not null then 0 else 10 end; end if;';
    IF position(v_new in v_def) = 0 THEN
      v_old := 'if v_shipping is null then v_shipping:=case when v_subtotal>=160 then 0 else 35 end; end if;';
      IF position(v_old in v_def) = 0 THEN
        v_old := 'if v_shipping is null then v_shipping:=case when v_order.bundle_offer_key is not null then 0 else 35 end; end if;';
      END IF;
      IF position(v_old in v_def) = 0 THEN
        RAISE EXCEPTION 'Unexpected staff_edit_order_full shipping fallback';
      END IF;
      v_def := replace(v_def, v_old, v_new);
    END IF;

    EXECUTE v_def;
  END IF;
END
$migration$;
