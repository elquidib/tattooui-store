drop policy if exists "order confirmer read new orders" on public.orders;
create policy "order confirmer read pending and confirmed orders"
on public.orders
for select
to authenticated
using (
  status in ('new', 'confirmed')
  and exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid())
      and p.role = 'order_confirmer'
  )
);