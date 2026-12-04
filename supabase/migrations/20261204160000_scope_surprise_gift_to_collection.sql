-- Keep bundle surprise gifts within the configured gift collection.
-- Only single-style tattoo products qualify; multi-piece sets are excluded.
-- If all eligible styles were selected by the customer, fall back to a random
-- eligible style in the same collection so checkout does not fail.
DO $migration$
DECLARE
  v_def text;
  v_old text;
  v_new text;
BEGIN
  v_def := pg_get_functiondef('public.place_cod_order(text,text,text,text,text,jsonb,text,text,text)'::regprocedure);
  v_old := $old$
      WHERE p.status = 'active'
        AND p.stock > 0
        AND NOT EXISTS (
          SELECT 1 FROM jsonb_array_elements(p_items) x
          WHERE x->>'product_id' = p.id::text
        )
      ORDER BY random()
      LIMIT 1
      FOR UPDATE OF p SKIP LOCKED;
$old$;
  v_new := $new$
      WHERE p.status = 'active'
        AND p.stock > 0
        AND EXISTS (
          SELECT 1
          FROM public.product_collections gift_pc
          WHERE gift_pc.product_id = p.id
            AND gift_pc.collection_id = v_bundle_gift_collection_id
        )
        AND NOT EXISTS (
          SELECT 1
          FROM unnest(coalesce(p.tags, ARRAY[]::text[])) AS gift_tag
          WHERE lower(gift_tag) LIKE '%2 piece%'
        )
        AND NOT EXISTS (
          SELECT 1 FROM jsonb_array_elements(p_items) x
          WHERE x->>'product_id' = p.id::text
        )
      ORDER BY random()
      LIMIT 1
      FOR UPDATE OF p SKIP LOCKED;
$new$;
  IF position(v_old in v_def) = 0 THEN
    RAISE EXCEPTION 'Expected surprise gift selection block was not found in place_cod_order.';
  END IF;
  v_def := replace(v_def, v_old, v_new);

  v_old := $old$IF NOT FOUND THEN
        RAISE EXCEPTION 'No in-stock surprise gift is available right now.';
      END IF;$old$;
  v_new := $new$IF NOT FOUND THEN
        SELECT p.id, p.name
        INTO v_bundle_gift_id, v_bundle_gift_name
        FROM public.products p
        WHERE p.status = 'active'
          AND p.stock > 0
          AND EXISTS (
            SELECT 1
            FROM public.product_collections gift_pc
            WHERE gift_pc.product_id = p.id
              AND gift_pc.collection_id = v_bundle_gift_collection_id
          )
          AND NOT EXISTS (
            SELECT 1
            FROM unnest(coalesce(p.tags, ARRAY[]::text[])) AS gift_tag
            WHERE lower(gift_tag) LIKE '%2 piece%'
          )
        ORDER BY random()
        LIMIT 1
        FOR UPDATE OF p SKIP LOCKED;
      END IF;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'No in-stock surprise gift is available right now.';
      END IF;$new$;
  IF position(v_old in v_def) = 0 THEN
    RAISE EXCEPTION 'Expected surprise gift availability block was not found in place_cod_order.';
  END IF;
  v_def := replace(v_def, v_old, v_new);
  EXECUTE v_def;

  v_def := pg_get_functiondef('public.get_public_bundle_offer(text)'::regprocedure);
  v_old := $old$
        AND (
          SELECT count(*)
          FROM public.products gift_candidate
          WHERE gift_candidate.status = 'active'
            AND gift_candidate.stock > 0
        ) > o.required_item_count
$old$;
  v_new := $new$
        AND (
          SELECT count(*)
          FROM public.products gift_candidate
          JOIN public.product_collections gift_pc
            ON gift_pc.product_id = gift_candidate.id
           AND gift_pc.collection_id = o.gift_collection_id
          WHERE gift_candidate.status = 'active'
            AND gift_candidate.stock > 0
            AND NOT EXISTS (
              SELECT 1
              FROM unnest(coalesce(gift_candidate.tags, ARRAY[]::text[])) AS gift_tag
              WHERE lower(gift_tag) LIKE '%2 piece%'
            )
        ) > 0
$new$;
  IF position(v_old in v_def) = 0 THEN
    RAISE EXCEPTION 'Expected public bundle gift validation block was not found.';
  END IF;
  v_def := replace(v_def, v_old, v_new);
  EXECUTE v_def;
END;
$migration$;
