create or replace function public.staff_edit_order_full(
  p_order_id uuid,
  p_staff_id uuid,
  p_customer_name text,
  p_phone text,
  p_city text,
  p_address text,
  p_notes text,
  p_shipping numeric,
  p_items jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_order public.orders%rowtype;
  v_item jsonb;
  v_item_id uuid;
  v_product_id uuid;
  v_qty integer;
  v_price numeric;
  v_name text;
  v_old record;
  v_subtotal numeric := 0;
  v_total numeric;
  v_phone text;
  v_digits text;
  v_customer_name text;
  v_city text;
  v_address text;
  v_notes text;
  v_shipping numeric;
begin
  select * into v_order from public.orders where id=p_order_id for update;
  if not found then raise exception 'الطلب غير موجود'; end if;

  v_customer_name:=trim(coalesce(p_customer_name,''));
  v_city:=trim(coalesce(p_city,''));
  v_address:=trim(coalesce(p_address,''));
  v_notes:=trim(coalesce(p_notes,''));
  if length(v_customer_name)<2 or length(v_customer_name)>120 then raise exception 'اسم الزبون غير صحيح'; end if;
  if length(v_city)<2 or length(v_city)>120 then raise exception 'المدينة غير صحيحة'; end if;
  if length(v_address)<2 or length(v_address)>500 then raise exception 'العنوان غير صحيح'; end if;
  if length(v_notes)>1000 then raise exception 'الملاحظات طويلة بزاف'; end if;
  if p_shipping is null or p_shipping<0 or p_shipping>1000 then raise exception 'ثمن التوصيل غير صحيح'; end if;
  if jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)<1 or jsonb_array_length(p_items)>30 then raise exception 'خاص الطلب يحتوي على منتج واحد على الأقل'; end if;

  v_digits:=regexp_replace(coalesce(p_phone,''),'[^0-9]','','g');
  if v_digits ~ '^00212[567][0-9]{8}$' then v_digits:=substring(v_digits from 5);
  elsif v_digits ~ '^212[567][0-9]{8}$' then v_digits:=substring(v_digits from 4);
  elsif v_digits ~ '^0[567][0-9]{8}$' then v_digits:=substring(v_digits from 2);
  end if;
  if v_digits !~ '^[567][0-9]{8}$' then raise exception 'رقم الهاتف المغربي غير صحيح'; end if;
  v_phone:='+212'||v_digits;

  if v_order.status not in ('cancelled','returned') then
    -- Restore stock for items removed from the edited order.
    for v_old in select oi.id,oi.product_id,oi.quantity from public.order_items oi where oi.order_id=p_order_id loop
      if not exists(select 1 from jsonb_array_elements(p_items) x where nullif(x->>'item_id','')::uuid=v_old.id) then
        if v_old.product_id is not null then
          update public.products set stock=stock+v_old.quantity,updated_at=now() where id=v_old.product_id;
        end if;
        delete from public.order_items where id=v_old.id;
      end if;
    end loop;
  else
    for v_old in select oi.id from public.order_items oi where oi.order_id=p_order_id loop
      if not exists(select 1 from jsonb_array_elements(p_items) x where nullif(x->>'item_id','')::uuid=v_old.id) then
        delete from public.order_items where id=v_old.id;
      end if;
    end loop;
  end if;

  for v_item in select * from jsonb_array_elements(p_items) loop
    v_item_id:=nullif(v_item->>'item_id','')::uuid;
    v_product_id:=nullif(v_item->>'product_id','')::uuid;
    v_qty:=nullif(v_item->>'quantity','')::integer;
    v_price:=nullif(v_item->>'unit_price','')::numeric;
    v_name:=trim(coalesce(v_item->>'product_name',''));
    if v_qty is null or v_qty<1 or v_qty>99 then raise exception 'الكمية خاصها تكون بين 1 و99'; end if;
    if v_price is null or v_price<0 or v_price>10000 then raise exception 'ثمن المنتج غير صحيح'; end if;
    if v_name='' or length(v_name)>250 then raise exception 'اسم المنتج غير صحيح'; end if;
    v_subtotal:=v_subtotal+(v_qty*v_price);

    if v_item_id is not null then
      select id,product_id,quantity into v_old from public.order_items where id=v_item_id and order_id=p_order_id for update;
      if not found then raise exception 'عنصر من الطلب غير صحيح'; end if;
      if v_order.status not in ('cancelled','returned') and v_old.product_id is not null then
        if v_qty<v_old.quantity then
          update public.products set stock=stock+(v_old.quantity-v_qty),updated_at=now() where id=v_old.product_id;
        elsif v_qty>v_old.quantity then
          update public.products set stock=stock-(v_qty-v_old.quantity),updated_at=now() where id=v_old.product_id and stock >= (v_qty-v_old.quantity);
          if not found then raise exception 'المخزون لا يكفي لزيادة الكمية'; end if;
        end if;
      end if;
      update public.order_items set product_name=v_name,unit_price=v_price,quantity=v_qty,line_total=v_qty*v_price where id=v_item_id;
    else
      if v_product_id is null then raise exception 'اختاري المنتج المضاف'; end if;
      if v_order.status not in ('cancelled','returned') then
        update public.products set stock=stock-v_qty,updated_at=now() where id=v_product_id and stock>=v_qty;
        if not found then raise exception 'المخزون لا يكفي للمنتج المضاف'; end if;
      end if;
      insert into public.order_items(order_id,product_id,product_name,unit_price,quantity,line_total)
      values(p_order_id,v_product_id,v_name,v_price,v_qty,v_qty*v_price);
    end if;
  end loop;

  v_total:=v_subtotal+p_shipping;
  update public.orders set customer_name=v_customer_name,phone=v_phone,city=v_city,address=v_address,notes=nullif(v_notes,''),subtotal=v_subtotal,shipping=p_shipping,total=v_total,updated_at=now() where id=p_order_id;
  if v_order.customer_id is not null then
    update public.customers set name=v_customer_name,phone=v_phone,phone_normalized=v_phone,city=v_city,address=v_address,notes=nullif(v_notes,''),updated_at=now() where id=v_order.customer_id;
  end if;
  insert into public.staff_order_actions(order_id,staff_id,action_type) values(p_order_id,p_staff_id,'edited');
  return jsonb_build_object('ok',true,'subtotal',v_subtotal,'shipping',p_shipping,'total',v_total);
end;
$$;
revoke all on function public.staff_edit_order_full(uuid,uuid,text,text,text,text,text,numeric,jsonb) from public,anon,authenticated;
grant execute on function public.staff_edit_order_full(uuid,uuid,text,text,text,text,text,numeric,jsonb) to service_role;