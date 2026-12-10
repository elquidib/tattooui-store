-- Isolated Tattooui order-confirmation staff access.
alter table public.profiles drop constraint if exists profiles_role_check;
alter table public.profiles
  add constraint profiles_role_check
  check (role = any (array['admin'::text, 'customer'::text, 'order_confirmer'::text]));

create table if not exists public.staff_order_followups (
  order_id uuid primary key references public.orders(id) on delete cascade,
  created_by uuid not null references auth.users(id) on delete restrict,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.staff_order_followups enable row level security;

create table if not exists public.staff_order_actions (
  id bigint generated always as identity primary key,
  order_id uuid not null references public.orders(id) on delete cascade,
  staff_id uuid not null references auth.users(id) on delete restrict,
  action_type text not null check (action_type in ('confirmed','cancelled','call_later')),
  created_at timestamptz not null default now()
);
alter table public.staff_order_actions enable row level security;

drop policy if exists "order confirmer read new orders" on public.orders;
create policy "order confirmer read new orders"
on public.orders for select to authenticated
using (
  status = 'new'
  and exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid()) and p.role = 'order_confirmer'
  )
);

drop policy if exists "order confirmer read new order items" on public.order_items;
create policy "order confirmer read new order items"
on public.order_items for select to authenticated
using (
  exists (
    select 1
    from public.orders o
    join public.profiles p on p.id = (select auth.uid())
    where o.id = order_items.order_id
      and o.status = 'new'
      and p.role = 'order_confirmer'
  )
);

drop policy if exists "order confirmer read followups" on public.staff_order_followups;
create policy "order confirmer read followups"
on public.staff_order_followups for select to authenticated
using (
  exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid()) and p.role = 'order_confirmer'
  )
);

drop policy if exists "admins read staff order actions" on public.staff_order_actions;
create policy "admins read staff order actions"
on public.staff_order_actions for select to authenticated
using (
  exists (
    select 1 from public.profiles p
    where p.id = (select auth.uid()) and p.role = 'admin'
  )
);

create or replace function public.staff_mark_order_status(p_order_id uuid, p_status text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  select p.role into v_role
  from public.profiles p
  where p.id = auth.uid();

  if v_role <> 'order_confirmer' then
    raise exception 'Not authorized';
  end if;

  if p_status not in ('confirmed', 'cancelled') then
    raise exception 'Invalid status';
  end if;

  update public.orders
  set status = p_status, updated_at = now()
  where id = p_order_id and status = 'new';

  if not found then
    raise exception 'Order is no longer new or does not exist';
  end if;

  delete from public.staff_order_followups where order_id = p_order_id;

  insert into public.staff_order_actions(order_id, staff_id, action_type)
  values (p_order_id, auth.uid(), p_status);
end;
$$;

create or replace function public.staff_mark_call_later(p_order_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text;
begin
  if auth.uid() is null then
    raise exception 'Authentication required';
  end if;

  select p.role into v_role
  from public.profiles p
  where p.id = auth.uid();

  if v_role <> 'order_confirmer' then
    raise exception 'Not authorized';
  end if;

  if not exists (
    select 1 from public.orders o
    where o.id = p_order_id and o.status = 'new'
  ) then
    raise exception 'Order is no longer new or does not exist';
  end if;

  insert into public.staff_order_followups(order_id, created_by, created_at, updated_at)
  values (p_order_id, auth.uid(), now(), now())
  on conflict (order_id)
  do update set created_by = excluded.created_by, updated_at = now();

  insert into public.staff_order_actions(order_id, staff_id, action_type)
  values (p_order_id, auth.uid(), 'call_later');
end;
$$;

revoke all on function public.staff_mark_order_status(uuid, text) from public, anon;
revoke all on function public.staff_mark_call_later(uuid) from public, anon;
grant execute on function public.staff_mark_order_status(uuid, text) to authenticated;
grant execute on function public.staff_mark_call_later(uuid) to authenticated;
