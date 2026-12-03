-- TATTO✦OUI Build Your Bundle: public offer read foundation.
-- This migration is intentionally staged in Git only. Do not apply to production
-- until the isolated preview path and schema review are complete.

create table if not exists public.bundle_offers (
  id uuid primary key default gen_random_uuid(),
  offer_key text not null unique,
  title text not null,
  subtitle text,
  required_item_count integer not null check (required_item_count between 1 and 20),
  fixed_price numeric(10,2) not null default 0 check (fixed_price >= 0),
  badge text,
  gift_product_id uuid references public.products(id) on delete set null,
  gift_collection_id uuid references public.collections(id) on delete set null,
  gift_mode text not null default 'surprise_tattoo' check (gift_mode in ('none','specific_product','surprise_tattoo','gift_collection')),
  is_active boolean not null default false,
  starts_at timestamptz,
  ends_at timestamptz,
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint bundle_offer_key_format check (offer_key ~ '^[a-zA-Z0-9_-]{1,64}$'),
  constraint bundle_offer_window_check check (ends_at is null or starts_at is null or ends_at > starts_at),
  constraint bundle_offer_active_price_check check (not is_active or fixed_price > 0)
);

create table if not exists public.bundle_offer_products (
  offer_id uuid not null references public.bundle_offers(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete cascade,
  is_enabled boolean not null default true,
  created_at timestamptz not null default now(),
  primary key (offer_id, product_id)
);


-- Previously agreed price ladder. Offers remain disabled until the store owner
-- explicitly activates them after Gate 3/4 and end-to-end preview testing.
insert into public.bundle_offers
  (offer_key, title, subtitle, required_item_count, fixed_price, badge, gift_mode, is_active, sort_order)
values
  ('3', 'Pack de 3 tatouages', 'Choisissez 3 designs éligibles et recevez un cadeau offert.', 3, 139, null, 'surprise_tattoo', false, 10),
  ('5', 'Pack de 5 tatouages', 'Choisissez 5 designs éligibles et recevez un cadeau offert.', 5, 159, 'Most Popular · Best Value', 'surprise_tattoo', false, 20),
  ('7', 'Pack de 7 tatouages', 'Choisissez 7 designs éligibles et recevez un cadeau offert.', 7, 199, null, 'surprise_tattoo', false, 30)
on conflict (offer_key) do nothing;

create index if not exists bundle_offers_public_lookup_idx
  on public.bundle_offers (offer_key, is_active, sort_order);
create index if not exists bundle_offer_products_product_idx
  on public.bundle_offer_products (product_id);

alter table public.bundle_offers enable row level security;
alter table public.bundle_offer_products enable row level security;

-- No direct table access for storefront visitors. Public reads go through the
-- narrowly scoped function below; admin write access is added with the admin gate.
revoke all on table public.bundle_offers from anon, authenticated;
revoke all on table public.bundle_offer_products from anon, authenticated;

create or replace function public.get_public_bundle_offer(p_offer_key text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_offer jsonb;
begin
  if p_offer_key is null or length(p_offer_key) > 64 then
    return null;
  end if;

  select jsonb_build_object(
    'id', o.id,
    'offer_key', o.offer_key,
    'title', o.title,
    'subtitle', o.subtitle,
    'required_item_count', o.required_item_count,
    'fixed_price', o.fixed_price,
    'badge', o.badge,
    'gift_mode', o.gift_mode,
    'gift_product', case when gift.id is null then null else jsonb_build_object(
      'id', gift.id,
      'name', gift.name,
      'image_urls', gift.image_urls
    ) end,
    'gift_collection', case when gift_collection.id is null then null else jsonb_build_object(
      'id', gift_collection.id,
      'name', gift_collection.name
    ) end,
    'starts_at', o.starts_at,
    'ends_at', o.ends_at,
    'products', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', p.id,
        'name', p.name,
        'description', p.description,
        'image_urls', p.image_urls,
        'tags', p.tags,
        'stock', p.stock
      ) order by p.sort_order asc, p.created_at desc)
      from public.bundle_offer_products op
      join public.products p on p.id = op.product_id
      where op.offer_id = o.id
        and op.is_enabled = true
        and p.status = 'active'
        and p.stock > 0
    ), '[]'::jsonb)
  )
  into v_offer
  from public.bundle_offers o
  left join public.products gift on gift.id = o.gift_product_id
  left join public.collections gift_collection on gift_collection.id = o.gift_collection_id
  where o.offer_key = p_offer_key
    and o.is_active = true
    and (o.starts_at is null or o.starts_at <= now())
    and (o.ends_at is null or o.ends_at > now())
    and (
      select count(*)
      from public.bundle_offer_products eligible_count
      join public.products available_tattoo on available_tattoo.id = eligible_count.product_id
      where eligible_count.offer_id = o.id
        and eligible_count.is_enabled = true
        and available_tattoo.status = 'active'
        and available_tattoo.stock > 0
    ) >= o.required_item_count
    and (
      (o.gift_mode = 'specific_product'
        and gift.status = 'active'
        and gift.stock > 0
        and not exists (
          select 1 from public.bundle_offer_products eligible_gift
          where eligible_gift.offer_id = o.id
            and eligible_gift.product_id = gift.id
            and eligible_gift.is_enabled = true
        ))
      or (
        o.gift_mode in ('surprise_tattoo','gift_collection')
        and exists (
          select 1
          from public.product_collections gift_pc
          join public.products gift_candidate on gift_candidate.id = gift_pc.product_id
          join public.collections gift_pool on gift_pool.id = gift_pc.collection_id
          where gift_pc.collection_id = o.gift_collection_id
            and gift_pool.status = 'active'
            and gift_candidate.status = 'active'
            and gift_candidate.stock > 0
            and not exists (
              select 1 from public.bundle_offer_products eligible_gift
              where eligible_gift.offer_id = o.id
                and eligible_gift.product_id = gift_candidate.id
                and eligible_gift.is_enabled = true
            )
        )
      )
    );

  return v_offer;
end;
$$;

revoke all on function public.get_public_bundle_offer(text) from public;
grant execute on function public.get_public_bundle_offer(text) to anon, authenticated;
