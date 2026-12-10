
drop policy if exists "public create cod orders" on public.orders;
drop policy if exists "public create cod order items" on public.order_items;

create or replace function public.place_cod_order(
  p_customer_name text,
  p_phone text,
  p_city text,
  p_address text,
  p_notes text,
  p_items jsonb
)
returns table(order_id uuid, order_number bigint, subtotal numeric, shipping numeric, total numeric)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_customer_id uuid;
  v_order_id uuid;
  v_order_number bigint;
  v_subtotal numeric := 0;
  v_shipping numeric := 20;
  v_total numeric;
  v_item jsonb;
  v_product_id uuid;
  v_qty integer;
  v_price numeric;
  v_stock integer;
  v_name text;
  v_status text;
begin
  if coalesce(length(trim(p_customer_name)),0) < 2 then raise exception 'Please enter your full name.'; end if;
  if coalesce(length(regexp_replace(p_phone,'[^0-9]','','g')),0) < 9 then raise exception 'Please enter a valid phone number.'; end if;
  if coalesce(length(trim(p_city)),0) < 2 then raise exception 'Please enter your city.'; end if;
  if coalesce(length(trim(p_address)),0) < 2 then raise exception 'Please enter your area or address.'; end if;
  if jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) = 0 then raise exception 'Your cart is empty.'; end if;

  select coalesce(shipping_fee,20) into v_shipping from public.site_settings where id=true;
  v_shipping := coalesce(v_shipping,20);

  for v_item in select * from jsonb_array_elements(p_items)
  loop
    v_product_id := (v_item->>'product_id')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    if v_qty is null or v_qty < 1 or v_qty > 99 then raise exception 'Invalid product quantity.'; end if;

    select name, price, stock, status into v_name, v_price, v_stock, v_status
    from public.products where id=v_product_id for update;

    if not found or v_status <> 'active' then raise exception 'One of the products is no longer available.'; end if;
    if v_stock < v_qty then raise exception 'Not enough stock for %.', v_name; end if;
    v_subtotal := v_subtotal + (v_price * v_qty);
  end loop;

  v_total := v_subtotal + v_shipping;

  select id into v_customer_id
  from public.customers
  where phone = p_phone
  order by updated_at desc
  limit 1;

  if v_customer_id is null then
    insert into public.customers(name,phone,city,address,notes,order_count,total_spent)
    values(trim(p_customer_name),p_phone,trim(p_city),trim(p_address),nullif(trim(p_notes),''),1,v_total)
    returning id into v_customer_id;
  else
    update public.customers
    set name=trim(p_customer_name), city=trim(p_city), address=trim(p_address),
        notes=coalesce(nullif(trim(p_notes),''),notes),
        order_count=coalesce(order_count,0)+1,
        total_spent=coalesce(total_spent,0)+v_total,
        updated_at=now()
    where id=v_customer_id;
  end if;

  insert into public.orders(customer_id,customer_name,phone,city,address,notes,subtotal,shipping,total,payment_method,status)
  values(v_customer_id,trim(p_customer_name),p_phone,trim(p_city),trim(p_address),nullif(trim(p_notes),''),v_subtotal,v_shipping,v_total,'cod','new')
  returning id, order_number into v_order_id, v_order_number;

  for v_item in select * from jsonb_array_elements(p_items)
  loop
    v_product_id := (v_item->>'product_id')::uuid;
    v_qty := (v_item->>'quantity')::integer;
    select name, price into v_name, v_price from public.products where id=v_product_id;
    insert into public.order_items(order_id,product_id,product_name,unit_price,quantity,line_total)
    values(v_order_id,v_product_id,v_name,v_price,v_qty,v_price*v_qty);
    update public.products set stock=stock-v_qty, updated_at=now() where id=v_product_id;
  end loop;

  return query select v_order_id,v_order_number,v_subtotal,v_shipping,v_total;
end;
$$;

revoke all on function public.place_cod_order(text,text,text,text,text,jsonb) from public;
grant execute on function public.place_cod_order(text,text,text,text,text,jsonb) to anon, authenticated;
