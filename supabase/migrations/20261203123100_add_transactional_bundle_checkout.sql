-- Transactional Build Your Bundle checkout.
-- Runs the existing COD order function inside this transaction, then applies the configured
-- bundle price, shipping threshold, gift item, attribution, and order metadata atomically.

create unique index if not exists order_items_one_build_your_bundle_gift_uidx
  on public.order_items (order_id)
  where is_gift = true and promotion_code = 'BUILD_YOUR_BUNDLE';

create or replace function public.place_cod_bundle_order(
  p_customer_name text,
  p_phone text,
  p_city text,
  p_address text,
  p_notes text,
  p_items jsonb,
  p_idempotency_key text,
  p_discount_code text,
  p_bundle jsonb
)
returns table(
  order_id uuid,
  order_number bigint,
  subtotal numeric,
  discount_amount numeric,
  shipping numeric,
  total numeric
)
language plpgsql
security definer
set search_path = ''
set statement_timeout = '8s'
as $function$
declare
  v_offer public.bundle_offers%rowtype;
  v_base record;
  v_existing record;
  v_order public.orders%rowtype;
  v_product_id uuid;
  v_selected_ids uuid[] := array[]::uuid[];
  v_expected_count integer;
  v_selected_count integer;
  v_regular_subtotal numeric;
  v_bundle_subtotal numeric;
  v_discount numeric;
  v_shipping numeric;
  v_total numeric;
  v_shipping_fee numeric;
  v_gift_name text;
  v_gift_stock integer;
  v_gift_status text;
  v_gift_product_id uuid;
  v_gift_collection_product_ids uuid[] := array[]::uuid[];
  v_lock_ids uuid[] := array[]::uuid[];
  v_session_id text;
  v_utm_source text;
  v_utm_medium text;
  v_utm_campaign text;
  v_utm_content text;
  v_utm_term text;
begin
  if p_bundle is null or jsonb_typeof(p_bundle) <> 'object' then
    raise exception 'Bundle information is missing.';
  end if;
  if coalesce(length(trim(p_idempotency_key)),0) < 20
     or length(trim(p_idempotency_key)) > 100 then
    raise exception 'Invalid order request. Please try again.';
  end if;

  -- A retry must return the already-created bundle order even if the offer was
  -- disabled or edited after the first request committed.
  select o.id, o.order_number, o.subtotal, o.discount_amount, o.shipping, o.total,
         o.bundle_selection
    into v_existing
  from public.orders o
  where o.idempotency_key = trim(p_idempotency_key)
  limit 1
  for update;

  if v_existing.id is not null then
    if coalesce(v_existing.bundle_selection->>'offer_key','') = trim(p_bundle->>'offer_key') then
      return query select v_existing.id, v_existing.order_number, v_existing.subtotal,
        v_existing.discount_amount, v_existing.shipping, v_existing.total;
      return;
    end if;
    raise exception 'This checkout key has already been used for a different order.';
  end if;

  if coalesce(trim(p_discount_code), '') <> '' then
    raise exception 'Discount codes cannot be combined with a bundle offer.';
  end if;

  select * into v_offer
  from public.bundle_offers
  where offer_key = trim(p_bundle->>'offer_key')
  for update;

  if not found or not v_offer.enabled then
    raise exception 'This bundle offer is no longer available.';
  end if;
  if v_offer.starts_at is not null and now() < v_offer.starts_at then
    raise exception 'This bundle offer is not active yet.';
  end if;
  if v_offer.ends_at is not null and now() >= v_offer.ends_at then
    raise exception 'This bundle offer has expired.';
  end if;

  if jsonb_typeof(p_bundle->'product_ids') <> 'array' then
    raise exception 'Please select your tattoos again.';
  end if;

  select count(*) into v_selected_count
  from jsonb_array_elements(p_bundle->'product_ids');

  v_expected_count := v_offer.tattoo_quantity;
  if v_selected_count <> v_expected_count then
    raise exception 'Please select exactly % tattoos for this offer.', v_expected_count;
  end if;

  begin
    select array_agg(x::uuid order by x::uuid)
      into v_selected_ids
    from jsonb_array_elements_text(p_bundle->'product_ids') as x;
  exception when invalid_text_representation then
    raise exception 'One of your selected tattoos is invalid.';
  end;

  select count(distinct selected_id)::integer into v_selected_count
  from unnest(v_selected_ids) as selected(selected_id);
  if cardinality(v_selected_ids) <> v_expected_count
     or v_selected_count <> v_expected_count then
    raise exception 'Duplicate tattoo selections are not allowed.';
  end if;

  if coalesce(jsonb_typeof(p_items), '') <> 'array'
     or jsonb_array_length(p_items) <> v_expected_count
     or exists (
       select 1 from jsonb_array_elements(p_items) item
       where coalesce((item->>'quantity')::integer, 0) <> 1
     ) then
    raise exception 'Bundle cart does not match the selected tattoos.';
  end if;

  if exists (
    select 1
    from unnest(v_selected_ids) selected(id)
    where not exists (
      select 1 from jsonb_array_elements(p_items) item
      where (item->>'product_id')::uuid = selected.id
    )
  ) then
    raise exception 'Bundle cart does not match the selected tattoos.';
  end if;

  if not v_offer.all_active_products and exists (
    select 1 from unnest(v_selected_ids) selected(id)
    where not exists (
      select 1 from public.bundle_offer_products eligible
      where eligible.offer_id = v_offer.id and eligible.product_id = selected.id
    )
  ) then
    raise exception 'One of the selected tattoos is not included in this offer.';
  end if;

  -- Lock selected tattoos and every possible collection gift in stable ID order before
  -- the base COD routine locks its selected items. This avoids cross-order gift/tattoo deadlocks.
  v_lock_ids := v_selected_ids;
  if v_offer.gift_enabled and v_offer.gift_type = 'specific_product' then
    v_lock_ids := array_append(v_lock_ids, v_offer.gift_product_id);
  elsif v_offer.gift_enabled and v_offer.gift_type = 'gift_collection' then
    select coalesce(array_agg(pc.product_id order by pc.product_id), array[]::uuid[])
      into v_gift_collection_product_ids
    from public.product_collections pc
    join public.products p on p.id = pc.product_id
    join public.collections c on c.id = pc.collection_id
    where pc.collection_id = v_offer.gift_collection_id
      and c.status = 'active' and p.status = 'active';
    v_lock_ids := v_lock_ids || v_gift_collection_product_ids;
  end if;

  perform 1
  from public.products p
  where p.id = any(v_lock_ids)
  order by p.id
  for update;

  -- Existing COD function performs authoritative product, stock, phone, customer,
  -- idempotency, rate-limit, and order-item checks under row locks.
  select * into v_base
  from public.place_cod_order(
    p_customer_name, p_phone, p_city, p_address, p_notes,
    p_items, p_idempotency_key, null
  );

  select * into v_order
  from public.orders
  where id = v_base.order_id
  for update;

  if v_order.bundle_offer_id is not null then
    if v_order.bundle_offer_id <> v_offer.id then
      raise exception 'This checkout key has already been used for a different order.';
    end if;
    return query select v_order.id, v_order.order_number, v_order.subtotal,
      v_order.discount_amount, v_order.shipping, v_order.total;
    return;
  end if;

  v_regular_subtotal := v_base.subtotal;
  if v_regular_subtotal < v_offer.bundle_price then
    raise exception 'This bundle price is higher than the selected tattoos total. Please contact the store.';
  end if;
  v_bundle_subtotal := v_offer.bundle_price;
  v_discount := v_regular_subtotal - v_bundle_subtotal;

  select coalesce(s.shipping_fee, 35) into v_shipping_fee
  from public.site_settings s where s.id = true;
  v_shipping_fee := greatest(coalesce(v_shipping_fee, 35), 0);
  v_shipping := case when v_bundle_subtotal >= 160 then 0 else v_shipping_fee end;
  v_total := v_bundle_subtotal + v_shipping;

  if v_offer.gift_enabled then
    v_gift_product_id := v_offer.gift_product_id;
    if v_offer.gift_type = 'specific_product' then
      select p.name, p.stock, p.status
        into v_gift_name, v_gift_stock, v_gift_status
      from public.products p
      where p.id = v_gift_product_id
      for update;

      if not found or v_gift_status <> 'active' or v_gift_stock < 1 then
        raise exception 'The free gift is currently unavailable. Please try again later.';
      end if;

      update public.products
      set stock = stock - 1, updated_at = now()
      where id = v_gift_product_id;
    elsif v_offer.gift_type = 'gift_collection' then
      select p.id, p.name, p.stock, p.status
        into v_gift_product_id, v_gift_name, v_gift_stock, v_gift_status
      from public.product_collections pc
      join public.products p on p.id = pc.product_id
      join public.collections c on c.id = pc.collection_id
      where pc.collection_id = v_offer.gift_collection_id
        and c.status = 'active' and p.status = 'active' and p.stock > 0
      order by p.sort_order, p.id
      limit 1;
      if not found then
        raise exception 'No gift is currently available in the selected gift collection.';
      end if;
      update public.products
      set stock = stock - 1, updated_at = now()
      where id = v_gift_product_id;
    elsif v_offer.gift_type = 'surprise_tattoo' then
      v_gift_product_id := null;
      v_gift_name := coalesce(nullif(trim(v_offer.gift_name), ''), 'Surprise tattoo');
    else
      raise exception 'The free gift for this offer is not configured correctly.';
    end if;

    insert into public.order_items (
      order_id, product_id, product_name, unit_price, quantity, line_total,
      is_gift, promotion_code, gift_selected_at
    ) values (
      v_order.id, v_gift_product_id, v_gift_name, 0, 1, 0,
      true, 'BUILD_YOUR_BUNDLE', now()
    );
  end if;

  v_session_id := nullif(trim(p_bundle->>'session_id'), '');
  v_utm_source := nullif(left(trim(p_bundle->>'utm_source'), 200), '');
  v_utm_medium := nullif(left(trim(p_bundle->>'utm_medium'), 200), '');
  v_utm_campaign := nullif(left(trim(p_bundle->>'utm_campaign'), 200), '');
  v_utm_content := nullif(left(trim(p_bundle->>'utm_content'), 200), '');
  v_utm_term := nullif(left(trim(p_bundle->>'utm_term'), 200), '');

  update public.orders
  set discount_amount = v_discount,
      discount_code = 'BUNDLE-' || upper(v_offer.offer_key),
      shipping = v_shipping,
      total = v_total,
      bundle_offer_id = v_offer.id,
      bundle_selection = jsonb_build_object(
        'offer_key', v_offer.offer_key,
        'product_ids', to_jsonb(v_selected_ids),
        'tattoo_quantity', v_expected_count,
        'bundle_price', v_bundle_subtotal,
        'gift_enabled', v_offer.gift_enabled,
        'gift_name', case when v_offer.gift_enabled then v_gift_name else null end
      ),
      bundle_session_id = v_session_id,
      bundle_utm_source = v_utm_source,
      bundle_utm_medium = v_utm_medium,
      bundle_utm_campaign = v_utm_campaign,
      bundle_utm_content = v_utm_content,
      bundle_utm_term = v_utm_term,
      updated_at = now()
  where id = v_order.id;

  if v_order.customer_id is not null then
    update public.customers
    set total_spent = greatest(coalesce(total_spent, 0) + (v_total - v_order.total), 0),
        updated_at = now()
    where id = v_order.customer_id;
  end if;

  insert into public.bundle_events (
    event_name, offer_id, session_id, order_id, metadata,
    utm_source, utm_medium, utm_campaign, utm_content, utm_term
  ) values (
    'order_completed', v_offer.id, v_session_id, v_order.id,
    jsonb_build_object('tattoo_quantity', v_expected_count, 'bundle_price', v_bundle_subtotal),
    v_utm_source, v_utm_medium, v_utm_campaign, v_utm_content, v_utm_term
  );

  return query select v_order.id, v_order.order_number, v_regular_subtotal,
    v_discount, v_shipping, v_total;
end;
$function$;

revoke all on function public.place_cod_bundle_order(text,text,text,text,text,jsonb,text,text,jsonb) from public;
revoke all on function public.place_cod_bundle_order(text,text,text,text,text,jsonb,text,text,jsonb) from anon, authenticated;
grant execute on function public.place_cod_bundle_order(text,text,text,text,text,jsonb,text,text,jsonb) to service_role;
