
CREATE OR REPLACE FUNCTION private.normalize_order_city_trigger()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
DECLARE
  v_source_city text;
  v_normalized text;
BEGIN
  v_source_city := NEW.city;
  IF NEW.city_original IS NULL THEN
    NEW.city_original := NEW.city;
  END IF;
  v_normalized := private.normalize_moroccan_city(v_source_city);
  NEW.city := v_normalized;
  IF NEW.city_original = NEW.city THEN
    NEW.city_original := NULL;
  END IF;
  RETURN NEW;
END;
$$;
