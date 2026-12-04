-- Retire Build Your Bundle again (the December 3 owner decision is authoritative).
-- Preserve bundle tables and order attribution columns for historical order readability.
UPDATE public.bundle_offers SET is_active = false, updated_at = now();

CREATE OR REPLACE FUNCTION public.get_public_bundle_offer(p_offer_key text)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path TO ''
AS $function$
  SELECT NULL::jsonb;
$function$;

REVOKE ALL ON FUNCTION public.get_public_bundle_offer(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.bundle_offers FROM PUBLIC, anon, authenticated;
REVOKE ALL ON TABLE public.bundle_offer_products FROM PUBLIC, anon, authenticated;
DROP POLICY IF EXISTS "admin manage bundle offers" ON public.bundle_offers;
DROP POLICY IF EXISTS "admin manage bundle offer products" ON public.bundle_offer_products;

-- Keep the historical order editor's stock handling and validation, but calculate
-- the amount due using the already-saved discount. The old function added shipping
-- to the gross subtotal and silently ignored discount_amount after edits.
CREATE OR REPLACE FUNCTION public.staff_edit_order_full(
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
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO ''
AS $function$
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
 v_phone_local text;
 v_digits text;
 v_customer_name text;
 v_city text;
 v_address text;
 v_notes text;
 v_shipping numeric;
 v_discount numeric;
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
 if jsonb_typeof(p_items)<>'array' or jsonb_array_length(p_items)<1 or jsonb_array_length(p_items)>30 then raise exception 'خاص الطلب يحتوي على منتج واحد على الأقل'; end if;

 v_digits:=regexp_replace(coalesce(p_phone,''),'[^0-9]','','g');
 if v_digits ~ '^00212[67][0-9]{8}$' then v_digits:=substring(v_digits from 5);
 elsif v_digits ~ '^212[67][0-9]{8}$' then v_digits:=substring(v_digits from 4);
 elsif v_digits ~ '^0[67][0-9]{8}$' then v_digits:=substring(v_digits from 2); end if;
 if v_digits !~ '^[67][0-9]{8}$' then raise exception 'رقم الهاتف خاصو يكون رقم مغربي صحيح يبدأ بـ 06 أو 07'; end if;
 v_phone_local:='0'||v_digits;

 if v_order.status not in ('cancelled','returned') then
  for v_old in select oi.id,oi.product_id,oi.quantity from public.order_items oi where oi.order_id=p_order_id loop
   if not exists(select 1 from jsonb_array_elements(p_items) x where nullif(x->>'item_id','')::uuid=v_old.id) then
    if v_old.product_id is not null then update public.products set stock=stock+v_old.quantity,updated_at=now() where id=v_old.product_id; end if;
    delete from public.order_items where id=v_old.id;
   end if;
  end loop;
 else
  for v_old in select oi.id from public.order_items oi where oi.order_id=p_order_id loop
   if not exists(select 1 from jsonb_array_elements(p_items) x where nullif(x->>'item_id','')::uuid=v_old.id) then delete from public.order_items where id=v_old.id; end if;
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
    if v_qty<v_old.quantity then update public.products set stock=stock+(v_old.quantity-v_qty),updated_at=now() where id=v_old.product_id;
    elsif v_qty>v_old.quantity then update public.products set stock=stock-(v_qty-v_old.quantity),updated_at=now() where id=v_old.product_id and stock >= (v_qty-v_old.quantity); if not found then raise exception 'المخزون لا يكفي لزيادة الكمية'; end if; end if;
   end if;
   update public.order_items set product_name=v_name,unit_price=v_price,quantity=v_qty,line_total=v_qty*v_price where id=v_item_id;
  else
   if v_product_id is null then raise exception 'اختاري المنتج المضاف'; end if;
   if v_order.status not in ('cancelled','returned') then update public.products set stock=stock-v_qty,updated_at=now() where id=v_product_id and stock>=v_qty; if not found then raise exception 'المخزون لا يكفي للمنتج المضاف'; end if; end if;
   insert into public.order_items(order_id,product_id,product_name,unit_price,quantity,line_total) values(p_order_id,v_product_id,v_name,v_price,v_qty,v_qty*v_price);
  end if;
 end loop;

 select case when v_subtotal>=160 then 0 else coalesce(shipping_fee,35) end
 into v_shipping from public.site_settings where id=true;
 if v_shipping is null then v_shipping:=case when v_subtotal>=160 then 0 else 35 end; end if;

 v_discount:=greatest(coalesce(v_order.discount_amount,0),0);
 v_total:=greatest(v_subtotal-v_discount,0)+v_shipping;

 update public.orders
 set customer_name=v_customer_name,phone=v_phone_local,city=v_city,address=v_address,
     notes=nullif(v_notes,''),subtotal=v_subtotal,shipping=v_shipping,total=v_total,updated_at=now()
 where id=p_order_id;

 if v_order.customer_id is not null then
  update public.customers
  set name=v_customer_name,phone=v_phone_local,phone_normalized=v_phone_local,
      city=v_city,address=v_address,notes=nullif(v_notes,''),updated_at=now()
  where id=v_order.customer_id;
 end if;

 insert into public.staff_order_actions(order_id,staff_id,action_type)
 values(p_order_id,p_staff_id,'edited');

 return jsonb_build_object(
   'ok',true,'subtotal',v_subtotal,'discount_amount',v_discount,
   'shipping',v_shipping,'total',v_total
 );
end;
$function$;
