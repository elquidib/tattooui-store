create schema if not exists private;
revoke all on schema private from public, anon;
grant usage on schema private to authenticated;

create or replace function private.staff_mark_order_status(p_order_id uuid, p_status text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_role text;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select p.role into v_role from public.profiles p where p.id = auth.uid();
  if v_role <> 'order_confirmer' then raise exception 'Not authorized'; end if;
  if p_status not in ('confirmed', 'cancelled') then raise exception 'Invalid status'; end if;
  update public.orders set status = p_status, updated_at = now()
  where id = p_order_id and status = 'new';
  if not found then raise exception 'Order is no longer new or does not exist'; end if;
  delete from public.staff_order_followups where order_id = p_order_id;
  insert into public.staff_order_actions(order_id, staff_id, action_type)
  values (p_order_id, auth.uid(), p_status);
end;
$$;

create or replace function private.staff_mark_call_later(p_order_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare v_role text;
begin
  if auth.uid() is null then raise exception 'Authentication required'; end if;
  select p.role into v_role from public.profiles p where p.id = auth.uid();
  if v_role <> 'order_confirmer' then raise exception 'Not authorized'; end if;
  if not exists (select 1 from public.orders o where o.id = p_order_id and o.status = 'new') then
    raise exception 'Order is no longer new or does not exist';
  end if;
  insert into public.staff_order_followups(order_id, created_by, created_at, updated_at)
  values (p_order_id, auth.uid(), now(), now())
  on conflict (order_id) do update set created_by = excluded.created_by, updated_at = now();
  insert into public.staff_order_actions(order_id, staff_id, action_type)
  values (p_order_id, auth.uid(), 'call_later');
end;
$$;

revoke all on function private.staff_mark_order_status(uuid, text) from public, anon;
revoke all on function private.staff_mark_call_later(uuid) from public, anon;
grant execute on function private.staff_mark_order_status(uuid, text) to authenticated;
grant execute on function private.staff_mark_call_later(uuid) to authenticated;

create or replace function public.staff_mark_order_status(p_order_id uuid, p_status text)
returns void language sql security invoker set search_path = ''
as $$ select private.staff_mark_order_status(p_order_id, p_status); $$;

create or replace function public.staff_mark_call_later(p_order_id uuid)
returns void language sql security invoker set search_path = ''
as $$ select private.staff_mark_call_later(p_order_id); $$;

revoke all on function public.staff_mark_order_status(uuid, text) from public, anon;
revoke all on function public.staff_mark_call_later(uuid) from public, anon;
grant execute on function public.staff_mark_order_status(uuid, text) to authenticated;
grant execute on function public.staff_mark_call_later(uuid) to authenticated;

create index if not exists staff_order_actions_order_id_idx on public.staff_order_actions(order_id);
create index if not exists staff_order_actions_staff_id_idx on public.staff_order_actions(staff_id);
create index if not exists staff_order_followups_created_by_idx on public.staff_order_followups(created_by);
