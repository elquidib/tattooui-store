CREATE TABLE IF NOT EXISTS public.bundle_events (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  event_name text NOT NULL,
  offer_id text,
  quantity integer,
  price numeric,
  session_id text,
  product_id uuid,
  campaign_source text,
  campaign_medium text,
  campaign_name text,
  campaign_content text,
  campaign_term text,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT bundle_events_quantity_positive CHECK (quantity IS NULL OR quantity BETWEEN 1 AND 20),
  CONSTRAINT bundle_events_price_nonnegative CHECK (price IS NULL OR price >= 0)
);

CREATE INDEX IF NOT EXISTS bundle_events_created_at_idx ON public.bundle_events(created_at DESC);
CREATE INDEX IF NOT EXISTS bundle_events_offer_event_idx ON public.bundle_events(offer_id,event_name,created_at DESC);
ALTER TABLE public.bundle_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.bundle_events FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.bundle_events TO authenticated;
GRANT INSERT (event_name,offer_id,quantity,price,session_id,product_id,campaign_source,campaign_medium,campaign_name,campaign_content,campaign_term) ON public.bundle_events TO anon, authenticated;
DROP POLICY IF EXISTS bundle_events_public_insert ON public.bundle_events;
CREATE POLICY bundle_events_public_insert ON public.bundle_events FOR INSERT TO anon, authenticated WITH CHECK (event_name IN ('bundle_landing_view','bundle_offer_view','bundle_offer_selected','bundle_selection_started','bundle_item_selected','bundle_item_removed','bundle_selection_completed','bundle_upgrade_viewed','bundle_upgrade_accepted','bundle_upgrade_declined','bundle_checkout_started','bundle_checkout_completed','bundle_order_confirmed','bundle_abandoned') AND session_id IS NOT NULL AND length(session_id)<=80);
DROP POLICY IF EXISTS bundle_events_admin_read ON public.bundle_events;
CREATE POLICY bundle_events_admin_read ON public.bundle_events
  FOR SELECT TO authenticated USING (coalesce(public.is_admin(),false));

CREATE OR REPLACE FUNCTION public.track_bundle_event(p_event jsonb)
RETURNS boolean
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path TO ''
AS $function$
DECLARE
  v_name text;
BEGIN
  v_name:=coalesce(p_event->>'event_name','');
  IF v_name NOT IN (
    'bundle_landing_view','bundle_offer_view','bundle_offer_selected',
    'bundle_selection_started','bundle_item_selected','bundle_item_removed',
    'bundle_selection_completed','bundle_upgrade_viewed','bundle_upgrade_accepted',
    'bundle_upgrade_declined','bundle_checkout_started','bundle_checkout_completed',
    'bundle_order_confirmed','bundle_abandoned'
  ) THEN
    RETURN false;
  END IF;

  INSERT INTO public.bundle_events(
    event_name,offer_id,quantity,price,session_id,product_id,
    campaign_source,campaign_medium,campaign_name,campaign_content,campaign_term
  ) VALUES (
    v_name,
    nullif(left(coalesce(p_event->>'offer_id',''),80),''),
    CASE WHEN coalesce(p_event->>'quantity','') ~ '^[0-9]{1,2}$' THEN (p_event->>'quantity')::integer ELSE NULL END,
    CASE WHEN coalesce(p_event->>'price','') ~ '^[0-9]+([.][0-9]{1,2})? THEN (p_event->>'price')::numeric ELSE NULL END,
    nullif(left(coalesce(p_event->>'session_id',''),80),''),
    CASE WHEN coalesce(p_event->>'product_id','') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN (p_event->>'product_id')::uuid ELSE NULL END,
    nullif(left(coalesce(p_event->>'utm_source',''),100),''),
    nullif(left(coalesce(p_event->>'utm_medium',''),100),''),
    nullif(left(coalesce(p_event->>'utm_campaign',''),100),''),
    nullif(left(coalesce(p_event->>'utm_content',''),100),''),
    nullif(left(coalesce(p_event->>'utm_term',''),100),'')
  );
  RETURN true;
END;
$function$;

REVOKE ALL ON FUNCTION public.track_bundle_event(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.track_bundle_event(jsonb) TO anon, authenticated;
 THEN (p_event->>'price')::numeric ELSE NULL END,
    nullif(left(coalesce(p_event->>'session_id',''),80),''),
    CASE WHEN coalesce(p_event->>'product_id','') ~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' THEN (p_event->>'product_id')::uuid ELSE NULL END,
    nullif(left(coalesce(p_event->>'utm_source',''),100),''),
    nullif(left(coalesce(p_event->>'utm_medium',''),100),''),
    nullif(left(coalesce(p_event->>'utm_campaign',''),100),''),
    nullif(left(coalesce(p_event->>'utm_content',''),100),''),
    nullif(left(coalesce(p_event->>'utm_term',''),100),'')
  );
  RETURN true;
END;
$function$;

REVOKE ALL ON FUNCTION public.track_bundle_event(jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.track_bundle_event(jsonb) TO anon, authenticated;
