-- Build Your Bundle v2: isolated, configurable foundation.
-- This migration is committed to the feature branch only. Do not apply to production until the
-- storefront, transactional checkout RPC, admin controls, and end-to-end tests are ready.

create table if not exists public.bundle_offers (
  id uuid primary key default gen_random_uuid(),
  offer_key text not null unique,
  name text not null,
  description text not null default '',
  tattoo_quantity integer not null check (tattoo_quantity between 1 and 20),
  bundle_price numeric(10,2) not null check (bundle_price >= 0),
  badge text,
  is_featured boolean not null default false,
  enabled boolean not null default false,
  all_active_products boolean not null default true,
  gift_enabled boolean not null default false,
  gift_type text check (gift_type in ('surprise_tattoo','specific_product','gift_collection')),
  gift_product_id uuid references public.products(id) on delete restrict,
  gift_collection_id uuid references public.collections(id) on delete restrict,
  gift_name text,
  gift_message text not null default '',
  starts_at timestamptz,
  ends_at timestamptz,
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint bundle_offer_dates_valid check (ends_at is null or starts_at is null or ends_at > starts_at),
  constraint bundle_offer_gift_config_valid check (
    (gift_enabled = false) or
    (gift_type is not null and
      (gift_type <> 'specific_product' or gift_product_id is not null) and
      (gift_type <> 'gift_collection' or gift_collection_id is not null))
  )
);

create table if not exists public.bundle_offer_products (
  offer_id uuid not null references public.bundle_offers(id) on delete cascade,
  product_id uuid not null references public.products(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (offer_id, product_id)
);

create table if not exists public.bundle_settings (
  id boolean primary key default true check (id),
  popup_enabled boolean not null default false,
  popup_delay_seconds integer not null default 8 check (popup_delay_seconds between 3 and 120),
  popup_cooldown_days integer not null default 7 check (popup_cooldown_days between 1 and 90),
  popup_title text not null default 'عرض خاص من Tattooui',
  popup_message text not null default 'اختار الباقة ديالك، واختار التاتو اللي عجبوك، واستافد من هدية مجانية',
  homepage_banner_enabled boolean not null default false,
  homepage_banner_text text not null default '',
  upgrade_enabled boolean not null default true,
  updated_at timestamptz not null default now()
);

insert into public.bundle_settings (id) values (true)
on conflict (id) do nothing;

-- Proposed prices from the brief are stored centrally but all offers remain disabled until
-- product eligibility, gift availability, checkout, and admin configuration are verified.
insert into public.bundle_offers
  (offer_key, name, description, tattoo_quantity, bundle_price, badge, is_featured, enabled, sort_order)
values
  ('3-tattoos', '3 Tattoos', 'Choose any 3 designs from the eligible catalog', 3, 139, null, false, false, 1),
  ('5-tattoos', '5 Tattoos', 'Choose any 5 designs from the eligible catalog', 5, 159, 'Most popular', true, false, 2),
  ('7-tattoos', '7 Tattoos', 'Choose any 7 designs from the eligible catalog', 7, 199, 'Best value', false, false, 3)
on conflict (offer_key) do nothing;

alter table public.orders
  add column if not exists bundle_offer_id uuid references public.bundle_offers(id) on delete set null,
  add column if not exists bundle_selection jsonb,
  add column if not exists bundle_session_id text,
  add column if not exists bundle_utm_source text,
  add column if not exists bundle_utm_medium text,
  add column if not exists bundle_utm_campaign text,
  add column if not exists bundle_utm_content text,
  add column if not exists bundle_utm_term text;

create table if not exists public.bundle_events (
  id bigint generated always as identity primary key,
  event_name text not null check (event_name in (
    'landing_view','offer_view','offer_selected','product_selected','product_removed',
    'selection_completed','gift_view','checkout_started','upgrade_viewed','upgrade_accepted','order_completed'
  )),
  offer_id uuid references public.bundle_offers(id) on delete set null,
  session_id text,
  order_id uuid references public.orders(id) on delete set null,
  metadata jsonb not null default '{}'::jsonb,
  utm_source text,
  utm_medium text,
  utm_campaign text,
  utm_content text,
  utm_term text,
  created_at timestamptz not null default now()
);

create index if not exists bundle_offers_storefront_idx
  on public.bundle_offers (enabled, sort_order);
create index if not exists bundle_offer_products_product_idx
  on public.bundle_offer_products (product_id);
create index if not exists bundle_events_created_at_idx
  on public.bundle_events (created_at desc);
create index if not exists bundle_events_offer_event_idx
  on public.bundle_events (offer_id, event_name, created_at desc);
create index if not exists orders_bundle_offer_id_idx
  on public.orders (bundle_offer_id) where bundle_offer_id is not null;

alter table public.bundle_offers enable row level security;
alter table public.bundle_offer_products enable row level security;
alter table public.bundle_settings enable row level security;
alter table public.bundle_events enable row level security;

-- Public visitors may only read offers that are currently active. Date validity is checked
-- again in the checkout RPC; this policy is only for storefront discovery.
drop policy if exists "public read active bundle offers" on public.bundle_offers;
create policy "public read active bundle offers"
  on public.bundle_offers for select to anon
  using (
    enabled = true
    and (starts_at is null or starts_at <= now())
    and (ends_at is null or ends_at > now())
  );

drop policy if exists "public read eligible bundle products" on public.bundle_offer_products;
create policy "public read eligible bundle products"
  on public.bundle_offer_products for select to anon
  using (exists (
    select 1 from public.bundle_offers o
    where o.id = offer_id and o.enabled = true
      and (o.starts_at is null or o.starts_at <= now())
      and (o.ends_at is null or o.ends_at > now())
      and o.all_active_products = false
  ));

-- Admin permissions mirror the existing profiles.role = 'admin' policy model.
drop policy if exists "admin manage bundle offers" on public.bundle_offers;
create policy "admin manage bundle offers"
  on public.bundle_offers for all to authenticated
  using (exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid()) and p.role = 'admin'
  ))
  with check (exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid()) and p.role = 'admin'
  ));

drop policy if exists "admin manage bundle offer products" on public.bundle_offer_products;
create policy "admin manage bundle offer products"
  on public.bundle_offer_products for all to authenticated
  using (exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid()) and p.role = 'admin'
  ))
  with check (exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid()) and p.role = 'admin'
  ));

drop policy if exists "public read bundle promotion settings" on public.bundle_settings;
create policy "public read bundle promotion settings"
  on public.bundle_settings for select to anon
  using (true);

drop policy if exists "admin manage bundle settings" on public.bundle_settings;
create policy "admin manage bundle settings"
  on public.bundle_settings for all to authenticated
  using (exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid()) and p.role = 'admin'
  ))
  with check (exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid()) and p.role = 'admin'
  ));

drop policy if exists "admin read bundle events" on public.bundle_events;
create policy "admin read bundle events"
  on public.bundle_events for select to authenticated
  using (exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid()) and p.role = 'admin'
  ));

grant select on public.bundle_offers, public.bundle_offer_products to anon, authenticated;
grant select, insert, update, delete on public.bundle_offers, public.bundle_offer_products, public.bundle_settings to authenticated;
grant select on public.bundle_settings, public.bundle_events to authenticated;
grant select on public.bundle_settings to anon;
grant select, insert on public.bundle_events to service_role;
grant usage, select on sequence public.bundle_events_id_seq to service_role;
