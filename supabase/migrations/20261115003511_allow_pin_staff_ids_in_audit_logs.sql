alter table public.staff_order_actions drop constraint if exists staff_order_actions_staff_id_fkey;
alter table public.staff_order_followups drop constraint if exists staff_order_followups_created_by_fkey;
update public.profiles set role='customer' where role='order_confirmer';