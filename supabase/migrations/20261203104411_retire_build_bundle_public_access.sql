-- Retire public access to the removed Build Your Bundle feature.
-- Keep historical tables/functions and preserve the separate legacy Buy 2 Get 1 offer.
DROP POLICY IF EXISTS bundle_events_public_insert ON public.bundle_events;
DROP POLICY IF EXISTS bundle_events_admin_read ON public.bundle_events;
REVOKE ALL PRIVILEGES ON TABLE public.bundle_events FROM PUBLIC, anon, authenticated;
REVOKE EXECUTE ON FUNCTION public.track_bundle_event(jsonb) FROM PUBLIC, anon, authenticated;
REVOKE SELECT (bundle_system_config), INSERT (bundle_system_config), UPDATE (bundle_system_config), REFERENCES (bundle_system_config)
  ON TABLE public.site_settings FROM PUBLIC, anon, authenticated;
