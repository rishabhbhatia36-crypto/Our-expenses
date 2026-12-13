-- Our expenses: database setup for Supabase (run once)
-- Only the two emails in `members` can read or write anything.

create table if not exists public.members (
  email  text primary key,
  person text not null check (person in ('a','b'))   -- 'a' = Rishabh (earner), 'b' = wife
);

create table if not exists public.expenses (
  id         text primary key,
  amt        numeric(12,2) not null check (amt > 0),
  cat        text not null,
  date       date not null,
  note       text not null default '',
  who        text not null check (who in ('a','b','ab')),
  sa         numeric(4,3) check (sa between 0 and 1),     -- Rishabh's share when who = 'ab'
  by_email   text,
  at         bigint not null default (extract(epoch from now())*1000)::bigint,
  created_at timestamptz not null default now()
);
create index if not exists expenses_date_idx on public.expenses (date desc);

create table if not exists public.settings (
  id         text primary key default 'main',
  data       jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now()
);

create or replace function public.is_member() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.members m where lower(m.email) = lower(auth.jwt() ->> 'email'));
$$;

alter table public.members  enable row level security;
alter table public.expenses enable row level security;
alter table public.settings enable row level security;

drop policy if exists "members read"   on public.members;
drop policy if exists "expenses all"   on public.expenses;
drop policy if exists "settings all"   on public.settings;
create policy "members read" on public.members  for select to authenticated using (public.is_member());
create policy "expenses all" on public.expenses for all    to authenticated using (public.is_member()) with check (public.is_member());
create policy "settings all" on public.settings for all    to authenticated using (public.is_member()) with check (public.is_member());

-- live updates between the two phones
do $$ begin
  alter publication supabase_realtime add table public.expenses, public.settings;
exception when others then null; end $$;

-- the two logins (edit emails before running)
-- insert into public.members (email, person) values ('rishabh@example.com','a'), ('wife@example.com','b');
