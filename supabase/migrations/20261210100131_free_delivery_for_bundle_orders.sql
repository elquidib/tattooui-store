DO $migration$
DECLARE
  v_definition text;
  v_before integer;
  v_after integer;
BEGIN
  v_definition := pg_get_functiondef(
    'public.place_cod_order(text,text,text,text,text,jsonb,text,text,text)'::regprocedure
  );

  v_before := (length(v_definition) - length(replace(v_definition, 'v_shipping := 10;', ''))) / length('v_shipping := 10;');
  IF v_before <> 2 THEN
    RAISE EXCEPTION 'Expected two shipping assignments in place_cod_order, found %', v_before;
  END IF;

  v_definition := replace(
    v_definition,
    'v_shipping numeric := 10;',
    'v_shipping numeric := CASE WHEN p_bundle_offer_key IS NOT NULL THEN 0 ELSE 10 END;'
  );
  v_definition := replace(
    v_definition,
    'v_shipping := 10;',
    'v_shipping := CASE WHEN p_bundle_offer_key IS NOT NULL THEN 0 ELSE 10 END;'
  );

  EXECUTE v_definition;
END
$migration$;

CREATE OR REPLACE FUNCTION public.tattooui_set_nationwide_shipping()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO ''
AS $function$
BEGIN
  NEW.shipping := CASE WHEN NEW.bundle_offer_key IS NOT NULL THEN 0 ELSE 10 END;
  NEW.total := greatest(coalesce(NEW.subtotal,0)-coalesce(NEW.discount_amount,0),0) + NEW.shipping;
  RETURN NEW;
END;
$function$;