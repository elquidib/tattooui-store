
create extension if not exists pgcrypto;

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text,
  role text not null default 'admin' check (role in ('admin')),
  created_at timestamptz not null default now()
);

create table public.collections (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  slug text not null unique,
  description text,
  image_url text,
  status text not null default 'active' check (status in ('active','draft')),
  sort_order integer not null default 0,
  seo_title text,
  seo_description text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.products (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  slug text not null unique,
  description text,
  price numeric(10,2) not null default 0 check (price >= 0),
  compare_at_price numeric(10,2) check (compare_at_price is null or compare_at_price >= 0),
  sku text unique,
  stock integer not null default 0 check (stock >= 0),
  status text not null default 'active' check (status in ('active','draft','archived')),
  featured boolean not null default false,
  bestseller boolean not null default false,
  badge text,
  color text,
  tags text[] not null default '{}',
  image_urls text[] not null default '{}',
  seo_title text,
  seo_description text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.product_collections (
  product_id uuid not null references public.products(id) on delete cascade,
  collection_id uuid not null references public.collections(id) on delete cascade,
  primary key (product_id, collection_id)
);

create table public.customers (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  phone text not null,
  city text,
  address text,
  notes text,
  order_count integer not null default 0,
  total_spent numeric(12,2) not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.orders (
  id uuid primary key default gen_random_uuid(),
  order_number bigint generated always as identity unique,
  customer_id uuid references public.customers(id) on delete set null,
  customer_name text not null,
  phone text not null,
  city text,
  address text,
  notes text,
  subtotal numeric(12,2) not null default 0 check (subtotal >= 0),
  shipping numeric(12,2) not null default 0 check (shipping >= 0),
  total numeric(12,2) not null default 0 check (total >= 0),
  payment_method text not null default 'cod' check (payment_method = 'cod'),
  status text not null default 'new' check (status in ('new','confirmed','processing','shipped','delivered','cancelled','returned')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  product_id uuid references public.products(id) on delete set null,
  product_name text not null,
  unit_price numeric(10,2) not null check (unit_price >= 0),
  quantity integer not null check (quantity > 0),
  line_total numeric(12,2) not null check (line_total >= 0)
);

create table public.reviews (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products(id) on delete cascade,
  customer_name text not null,
  rating integer not null check (rating between 1 and 5),
  review_text text,
  image_url text,
  approved boolean not null default false,
  created_at timestamptz not null default now()
);

create table public.discounts (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  type text not null check (type in ('percentage','fixed')),
  value numeric(10,2) not null check (value >= 0),
  min_order_value numeric(10,2) not null default 0,
  max_uses integer,
  used_count integer not null default 0,
  starts_at timestamptz,
  ends_at timestamptz,
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create table public.site_settings (
  id boolean primary key default true,
  store_name text not null default 'TATTOOUI',
  logo_url text,
  hero_desktop_url text,
  hero_mobile_url text,
  hero_title text,
  hero_subtitle text,
  hero_button_text text,
  hero_button_url text,
  announcement_text text,
  whatsapp_number text,
  shipping_fee numeric(10,2) not null default 20,
  instagram_url text,
  facebook_url text,
  tiktok_url text,
  primary_color text,
  updated_at timestamptz not null default now(),
  constraint site_settings_singleton check (id = true)
);

insert into public.site_settings (id) values (true) on conflict (id) do nothing;

create index products_status_idx on public.products(status);
create index products_featured_idx on public.products(featured) where featured = true;
create index products_bestseller_idx on public.products(bestseller) where bestseller = true;
create index product_collections_collection_idx on public.product_collections(collection_id);
create index orders_status_idx on public.orders(status);
create index orders_created_idx on public.orders(created_at desc);
create index order_items_order_idx on public.order_items(order_id);
create index reviews_product_approved_idx on public.reviews(product_id, approved);

alter table public.profiles enable row level security;
alter table public.collections enable row level security;
alter table public.products enable row level security;
alter table public.product_collections enable row level security;
alter table public.customers enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;
alter table public.reviews enable row level security;
alter table public.discounts enable row level security;
alter table public.site_settings enable row level security;

create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.profiles
    where id = auth.uid() and role = 'admin'
  );
$$;

create policy "public read active products" on public.products for select using (status = 'active');
create policy "public read active collections" on public.collections for select using (status = 'active');
create policy "public read product collections" on public.product_collections for select using (
  exists (select 1 from public.products p where p.id = product_id and p.status = 'active')
  and exists (select 1 from public.collections c where c.id = collection_id and c.status = 'active')
);
create policy "public read approved reviews" on public.reviews for select using (approved = true);
create policy "public read site settings" on public.site_settings for select using (true);

create policy "public create orders" on public.orders for insert with check (
  payment_method = 'cod' and status = 'new'
);
create policy "public create order items" on public.order_items for insert with check (
  exists (select 1 from public.orders o where o.id = order_id and o.status = 'new')
);

create policy "admin profiles" on public.profiles for all using (public.is_admin()) with check (public.is_admin());
create policy "admin collections" on public.collections for all using (public.is_admin()) with check (public.is_admin());
create policy "admin products" on public.products for all using (public.is_admin()) with check (public.is_admin());
create policy "admin product collections" on public.product_collections for all using (public.is_admin()) with check (public.is_admin());
create policy "admin customers" on public.customers for all using (public.is_admin()) with check (public.is_admin());
create policy "admin orders" on public.orders for all using (public.is_admin()) with check (public.is_admin());
create policy "admin order items" on public.order_items for all using (public.is_admin()) with check (public.is_admin());
create policy "admin reviews" on public.reviews for all using (public.is_admin()) with check (public.is_admin());
create policy "admin discounts" on public.discounts for all using (public.is_admin()) with check (public.is_admin());
create policy "admin site settings" on public.site_settings for all using (public.is_admin()) with check (public.is_admin());
