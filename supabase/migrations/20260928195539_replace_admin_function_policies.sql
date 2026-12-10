
drop policy if exists "admin collections" on public.collections;
create policy "admin collections" on public.collections for all to authenticated
using ((select role from public.profiles where id=(select auth.uid()))='admin')
with check ((select role from public.profiles where id=(select auth.uid()))='admin');

drop policy if exists "admin customers" on public.customers;
create policy "admin customers" on public.customers for all to authenticated
using ((select role from public.profiles where id=(select auth.uid()))='admin')
with check ((select role from public.profiles where id=(select auth.uid()))='admin');

drop policy if exists "admin discounts" on public.discounts;
create policy "admin discounts" on public.discounts for all to authenticated
using ((select role from public.profiles where id=(select auth.uid()))='admin')
with check ((select role from public.profiles where id=(select auth.uid()))='admin');

drop policy if exists "admin order items" on public.order_items;
create policy "admin order items" on public.order_items for all to authenticated
using ((select role from public.profiles where id=(select auth.uid()))='admin')
with check ((select role from public.profiles where id=(select auth.uid()))='admin');

drop policy if exists "admin orders" on public.orders;
create policy "admin orders" on public.orders for all to authenticated
using ((select role from public.profiles where id=(select auth.uid()))='admin')
with check ((select role from public.profiles where id=(select auth.uid()))='admin');

drop policy if exists "admin product collections" on public.product_collections;
create policy "admin product collections" on public.product_collections for all to authenticated
using ((select role from public.profiles where id=(select auth.uid()))='admin')
with check ((select role from public.profiles where id=(select auth.uid()))='admin');

drop policy if exists "admin products" on public.products;
create policy "admin products" on public.products for all to authenticated
using ((select role from public.profiles where id=(select auth.uid()))='admin')
with check ((select role from public.profiles where id=(select auth.uid()))='admin');

drop policy if exists "admin reviews" on public.reviews;
create policy "admin reviews" on public.reviews for all to authenticated
using ((select role from public.profiles where id=(select auth.uid()))='admin')
with check ((select role from public.profiles where id=(select auth.uid()))='admin');

drop policy if exists "admin site settings" on public.site_settings;
create policy "admin site settings" on public.site_settings for all to authenticated
using ((select role from public.profiles where id=(select auth.uid()))='admin')
with check ((select role from public.profiles where id=(select auth.uid()))='admin');

drop policy if exists "admin profiles" on public.profiles;
create policy "admin profiles" on public.profiles for all to authenticated
using ((select auth.uid())=id)
with check ((select auth.uid())=id);

revoke execute on function public.is_admin() from anon, authenticated;
