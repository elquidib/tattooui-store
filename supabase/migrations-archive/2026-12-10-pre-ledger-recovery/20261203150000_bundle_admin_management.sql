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
