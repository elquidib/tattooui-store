
drop policy if exists "admins can upload product images" on storage.objects;
drop policy if exists "admins can update product images" on storage.objects;
drop policy if exists "admins can delete product images" on storage.objects;

create policy "admins can upload product images"
on storage.objects for insert
to authenticated
with check (
  bucket_id = 'product-images'
  and (select role from public.profiles where id = (select auth.uid())) = 'admin'
);

create policy "admins can update product images"
on storage.objects for update
to authenticated
using (
  bucket_id = 'product-images'
  and (select role from public.profiles where id = (select auth.uid())) = 'admin'
)
with check (
  bucket_id = 'product-images'
  and (select role from public.profiles where id = (select auth.uid())) = 'admin'
);

create policy "admins can delete product images"
on storage.objects for delete
to authenticated
using (
  bucket_id = 'product-images'
  and (select role from public.profiles where id = (select auth.uid())) = 'admin'
);
