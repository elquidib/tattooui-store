-- Atomic, admin-only delivery reconciliation. All rows update or none do.
create index if not exists bundle_offers_gift_collection_id_idx
  on public.bundle_offers (gift_collection_id)
  where gift_collection_id is not null;

create index if not exists bundle_offers_gift_product_id_idx
  on public.bundle_offers (gift_product_id)
  where gift_product_id is not null;

create or replace function public.admin_import_delivery_results(p_updates jsonb)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_expected integer;
  v_updated integer;
begin
  if auth.uid() is null or not exists (
    select 1 from public.profiles p
    where p.id = auth.uid() and p.role = 'admin'
  ) then
    raise exception 'Admin access required' using errcode = '42501';
  end if;

  if jsonb_typeof(p_updates) <> 'array' then
    raise exception 'Updates must be a JSON array';
  end if;

  v_expected := jsonb_array_length(p_updates);
  if v_expected < 1 or v_expected > 500 then
    raise exception 'Import must contain between 1 and 500 rows';
  end if;

  if exists (
    select 1
    from jsonb_array_elements(p_updates) x
    where coalesce(x->>'id','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
       or coalesce(x->>'order_number','') !~ '^[0-9]+$'
       or coalesce(x->>'status','') not in ('delivered','returned')
  ) then
    raise exception 'One or more delivery rows are invalid';
  end if;

  if (select count(distinct x->>'id') from jsonb_array_elements(p_updates) x) <> v_expected
     or (select count(distinct x->>'order_number') from jsonb_array_elements(p_updates) x) <> v_expected then
    raise exception 'Duplicate order IDs or order numbers are not allowed';
  end if;

  if (
    select count(*)
    from jsonb_array_elements(p_updates) x
    join public.orders o
      on o.id = (x->>'id')::uuid
     and o.order_number = (x->>'order_number')::bigint
     and o.status = 'shipped'
  ) <> v_expected then
    raise exception 'At least one order is missing, no longer shipped, or does not match its order number';
  end if;

  update public.orders o
  set status = x->>'status',
      updated_at = now()
  from jsonb_array_elements(p_updates) x
  where o.id = (x->>'id')::uuid
    and o.order_number = (x->>'order_number')::bigint
    and o.status = 'shipped';

  get diagnostics v_updated = row_count;
  if v_updated <> v_expected then
    raise exception 'Delivery import changed during processing; transaction rolled back';
  end if;

  return jsonb_build_object('updated_count', v_updated);
end;
$$;

revoke all on function public.admin_import_delivery_results(jsonb) from public, anon;
grant execute on function public.admin_import_delivery_results(jsonb) to authenticated;
