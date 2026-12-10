create table if not exists public.staff_accounts (
  id uuid primary key default gen_random_uuid(),
  username text not null unique check (username = lower(username) and username ~ '^[a-z0-9._-]{3,32}$'),
  display_name text not null,
  pin_salt text,
  pin_hash text,
  active boolean not null default true,
  failed_attempts integer not null default 0,
  locked_until timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table if not exists public.staff_sessions (
  token_hash text primary key,
  staff_id uuid not null references public.staff_accounts(id) on delete cascade,
  expires_at timestamptz not null,
  created_at timestamptz not null default now()
);
alter table public.staff_accounts enable row level security;
alter table public.staff_sessions enable row level security;
revoke all on public.staff_accounts from anon, authenticated;
revoke all on public.staff_sessions from anon, authenticated;
insert into public.staff_accounts (id, username, display_name, active)
select p.id, 'samira', coalesce(nullif(p.full_name,''),'Samira'), true
from public.profiles p
where p.role='order_confirmer'
on conflict (id) do update set display_name=excluded.display_name, active=true;
create index if not exists staff_sessions_expiry_idx on public.staff_sessions(expires_at);
create index if not exists staff_accounts_username_idx on public.staff_accounts(username);