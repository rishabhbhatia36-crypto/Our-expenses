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

-- recurring expenses: one row per rule. The nth occurrence is counted from `start`,
-- so a rule that starts on the 31st gives 28 Feb and then 31 Mar.
create or replace function public.recurring_date(start date, unit text, every int, n int) returns date
language sql immutable set search_path = '' as $$
  select (start + case unit when 'week'  then make_interval(days   => 7 * every * n)
                            when 'month' then make_interval(months => every * n)
                            else              make_interval(years  => every * n) end)::date;
$$;

create table if not exists public.recurring (
  id         text primary key,
  amt        numeric(12,2) not null check (amt > 0),
  cat        text not null,
  note       text not null default '',
  who        text not null check (who in ('a','b','ab')),
  sa         numeric(4,3) check (sa between 0 and 1),     -- Rishabh's share when who = 'ab'
  start      date not null check (start >= '2020-01-01'),
  unit       text not null check (unit in ('week','month','year')),
  every      int  not null default 1 check (every between 1 and 52),
  done       int  not null default 0 check (done >= 0),   -- occurrences already added; back to 0 when start, unit or every change
  next       date generated always as (public.recurring_date(start, unit, every, done)) stored,
  by_email   text,
  created_at timestamptz not null default now()
);

alter table public.recurring enable row level security;
drop policy if exists "recurring all" on public.recurring;
create policy "recurring all" on public.recurring for all to authenticated using (public.is_member()) with check (public.is_member());
revoke all on public.recurring from anon;
grant select, insert, update, delete on public.recurring to authenticated;

-- Adds every expense that has come due and returns how many. The site calls it when it loads.
-- Safe to call from two phones at once: the row lock and the fixed id (r_<rule>_<date>) stop
-- duplicates, and `done` moves on, so a deleted occurrence doesn't come back.
create or replace function public.post_recurring(p_today date) returns int
language plpgsql security invoker set search_path = '' as $$
declare
  lim date := least(p_today, (now() at time zone 'utc')::date + 1);   -- a phone's clock can't run ahead
  r public.recurring; d date; k int; hit int; n int := 0;
begin
  for r in select * from public.recurring where next <= lim for update loop
    k := r.done;
    loop
      d := public.recurring_date(r.start, r.unit, r.every, k);
      exit when d > lim;
      insert into public.expenses (id, amt, cat, date, note, who, sa, by_email)
        values ('r_' || r.id || '_' || d, r.amt, r.cat, d, r.note, r.who, r.sa, r.by_email)
        on conflict (id) do nothing;
      get diagnostics hit = row_count;
      n := n + hit; k := k + 1;
    end loop;
    update public.recurring set done = k where id = r.id;
  end loop;
  return n;
end $$;
revoke execute on function public.post_recurring(date) from public, anon;
grant execute on function public.post_recurring(date) to authenticated;

-- savings: one row each time money is put in (amt above 0) or taken out (below 0).
-- The balance of cash, investments or bank is the sum of its rows. Shared by both people.
create table if not exists public.savings (
  id         text primary key,
  kind       text not null check (kind in ('cash','investments','bank')),
  amt        numeric(12,2) not null check (amt <> 0),
  date       date not null,
  note       text not null default '',
  by_email   text,
  at         bigint not null default (extract(epoch from now())*1000)::bigint,
  created_at timestamptz not null default now()
);

alter table public.savings enable row level security;
drop policy if exists "savings all" on public.savings;
create policy "savings all" on public.savings for all to authenticated using (public.is_member()) with check (public.is_member());
revoke all on public.savings from anon;
grant select, insert, update, delete on public.savings to authenticated;

-- live updates between the two phones
do $$ begin
  alter publication supabase_realtime add table public.expenses, public.settings;
exception when others then null; end $$;
do $$ begin
  alter publication supabase_realtime add table public.recurring;
exception when others then null; end $$;
do $$ begin
  alter publication supabase_realtime add table public.savings;
exception when others then null; end $$;

-- the two logins (edit emails before running)
-- insert into public.members (email, person) values ('rishabh@example.com','a'), ('wife@example.com','b');
