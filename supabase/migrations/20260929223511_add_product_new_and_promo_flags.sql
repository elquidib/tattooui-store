alter table public.products
  add column if not exists is_new boolean not null default false,
  add column if not exists is_promo boolean not null default false;

update public.products
set is_promo = (compare_at_price is not null and compare_at_price > price),
    is_new = true
where status = 'active';