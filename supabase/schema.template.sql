-- Let Them Village (LTVSM) — one schema for the public site (ltvsmf) and the back office (ltvsmfbo).
-- Every object is prefixed ltv_ so it can live in its own project OR share one with another app.
-- Safe to run more than once. Paste the CONTENTS of this file into Supabase → SQL Editor → Run.

-- ---------- team ----------
create table if not exists public.ltv_admin_roles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  role text not null check (role in ('viewer','editor','owner')),
  created_at timestamptz not null default now()
);
alter table public.ltv_admin_roles enable row level security;

create or replace function public.ltv_role() returns text
language sql stable security definer set search_path = '' as $$
  select role from public.ltv_admin_roles where user_id = auth.uid()
$$;
create or replace function public.ltv_is_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.ltv_admin_roles where user_id = auth.uid())
$$;
create or replace function public.ltv_can_edit() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.ltv_admin_roles where user_id = auth.uid() and role in ('editor','owner'))
$$;
create or replace function public.ltv_my_role() returns text
language sql stable security definer set search_path = '' as $$ select public.ltv_role() $$;

create or replace function public.ltv_claim_first_owner() returns text
language plpgsql volatile security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'sign in first'; end if;
  lock table public.ltv_admin_roles in exclusive mode;
  if exists (select 1 from public.ltv_admin_roles) then return 'taken'; end if;
  insert into public.ltv_admin_roles (user_id, role) values (auth.uid(), 'owner');
  return 'owner';
end $$;

create or replace function public.ltv_admin_grant(p_email text, p_role text) returns text
language plpgsql volatile security definer set search_path = '' as $$
declare v uuid;
begin
  if public.ltv_role() is distinct from 'owner' then raise exception 'only the owner can change the team'; end if;
  if p_role not in ('viewer','editor','owner') then raise exception 'role must be viewer, editor or owner'; end if;
  select id into v from auth.users where lower(email) = lower(trim(p_email)) limit 1;
  if v is null then return 'no_account'; end if;
  insert into public.ltv_admin_roles (user_id, role) values (v, p_role)
    on conflict (user_id) do update set role = excluded.role;
  return p_role;
end $$;

create or replace function public.ltv_admin_team() returns table (email text, role text, since timestamptz)
language sql stable security definer set search_path = '' as $$
  select u.email::text, r.role, r.created_at from public.ltv_admin_roles r join auth.users u on u.id = r.user_id
  where public.ltv_is_admin() order by r.created_at
$$;

-- ---------- public data: visits and enquiries (insert only through RPCs) ----------
create table if not exists public.ltv_visits (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  device_id text not null check (device_id ~ '^[A-Za-z0-9_-]{8,64}$'),
  area text not null check (area ~ '^[a-z]{2,20}$'),
  lang text check (lang ~ '^[a-z]{2}$'),
  country text check (char_length(country) <= 60),
  city text check (char_length(city) <= 60),
  is_sample boolean not null default false
);
create index if not exists ltv_visits_created on public.ltv_visits (created_at);
create index if not exists ltv_visits_device on public.ltv_visits (device_id, created_at);
alter table public.ltv_visits enable row level security;

create table if not exists public.ltv_enquiries (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  device_id text check (device_id ~ '^[A-Za-z0-9_-]{8,64}$'),
  name text not null check (char_length(name) between 1 and 120),
  email text not null check (email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' and char_length(email) <= 200),
  kind text not null check (kind in ('visit','booking','school','event','partner','volunteer','other')),
  group_size int check (group_size between 1 and 2000),
  preferred_date date,
  message text not null check (char_length(message) between 1 and 2000),
  country text check (char_length(country) <= 60),
  status text not null default 'new' check (status in ('new','replied','closed','hidden')),
  reply text check (char_length(reply) <= 2000),
  is_sample boolean not null default false
);
create index if not exists ltv_enquiries_created on public.ltv_enquiries (created_at);
alter table public.ltv_enquiries enable row level security;

-- One visit per device, page area and hour; at most 120 visits per device per hour.
create or replace function public.ltv_track(p_device text, p_area text, p_lang text default null, p_country text default null, p_city text default null)
returns json language plpgsql volatile security definer set search_path = '' as $$
begin
  if p_device !~ '^[A-Za-z0-9_-]{8,64}$' or p_area !~ '^[a-z]{2,20}$' then return json_build_object('ok', false); end if;
  if exists (select 1 from public.ltv_visits where device_id = p_device and area = p_area and created_at > now() - interval '1 hour')
     or (select count(*) from public.ltv_visits where device_id = p_device and created_at > now() - interval '1 hour') >= 120
  then return json_build_object('ok', true, 'dup', true); end if;
  insert into public.ltv_visits (device_id, area, lang, country, city)
  values (p_device, p_area, nullif(left(lower(p_lang), 2), ''), nullif(left(trim(p_country), 60), ''), nullif(left(trim(p_city), 60), ''));
  return json_build_object('ok', true);
end $$;

-- Enquiry form. No links allowed (spam), 5 per device per hour.
create or replace function public.ltv_enquire(p_device text, p_name text, p_email text, p_kind text, p_message text,
  p_group_size int default null, p_date date default null, p_country text default null)
returns json language plpgsql volatile security definer set search_path = '' as $$
begin
  if p_message ~* '(https?://|www\.|\[url)' then return json_build_object('ok', false, 'why', 'links'); end if;
  if p_device is not null and (select count(*) from public.ltv_enquiries where device_id = p_device and created_at > now() - interval '1 hour') >= 5
  then return json_build_object('ok', false, 'why', 'slow_down'); end if;
  insert into public.ltv_enquiries (device_id, name, email, kind, group_size, preferred_date, message, country)
  values (p_device, trim(p_name), lower(trim(p_email)), p_kind, p_group_size, p_date, trim(p_message), nullif(left(trim(p_country), 60), ''));
  return json_build_object('ok', true);
exception when check_violation or invalid_text_representation then
  return json_build_object('ok', false, 'why', 'invalid');
end $$;

-- ---------- back office: funder pipeline ----------
create table if not exists public.ltv_funders (
  id text primary key check (id ~ '^[a-z0-9_-]{2,40}$'),
  rank int not null,
  name text not null, region text, scope text, ticket text,
  min_usd numeric, max_usd numeric, kind text,
  strings int, strings_label text, arm text, pros text, cons text,
  deadline_type text, deadline text, link text, link_status text, lists text, flag text,
  repayable boolean not null default false,
  default_in_stack boolean not null default false,
  stage text not null default 'research' check (stage in ('research','contacted','applying','submitted','awarded','declined','parked')),
  ask_usd numeric check (ask_usd >= 0),
  awarded_usd numeric check (awarded_usd >= 0),
  next_step text check (char_length(next_step) <= 300),
  next_date date,
  updated_at timestamptz not null default now()
);
alter table public.ltv_funders enable row level security;
create or replace function public.ltv_touch() returns trigger language plpgsql set search_path = '' as $$
begin new.updated_at := now(); return new; end $$;
drop trigger if exists ltv_funders_touch on public.ltv_funders;
create trigger ltv_funders_touch before update on public.ltv_funders for each row execute function public.ltv_touch();

-- ---------- policies: anon reads and writes nothing directly; the team reads; editors change ----------
do $$ declare t text; begin
  foreach t in array array['ltv_visits','ltv_enquiries','ltv_funders','ltv_admin_roles'] loop
    execute format('drop policy if exists %I on public.%I', t || '_team_read', t);
    execute format('create policy %I on public.%I for select to authenticated using (public.ltv_is_admin())', t || '_team_read', t);
  end loop;
end $$;
drop policy if exists ltv_enquiries_edit on public.ltv_enquiries;
create policy ltv_enquiries_edit on public.ltv_enquiries for update to authenticated using (public.ltv_can_edit()) with check (public.ltv_can_edit());
drop policy if exists ltv_funders_edit on public.ltv_funders;
create policy ltv_funders_edit on public.ltv_funders for update to authenticated using (public.ltv_can_edit()) with check (public.ltv_can_edit());
drop policy if exists ltv_funders_add on public.ltv_funders;
create policy ltv_funders_add on public.ltv_funders for insert to authenticated with check (public.ltv_can_edit());

-- ---------- grants ----------
revoke all on public.ltv_visits, public.ltv_enquiries, public.ltv_funders, public.ltv_admin_roles from anon, authenticated;
grant select on public.ltv_visits, public.ltv_admin_roles to authenticated;
grant select, update (status, reply) on public.ltv_enquiries to authenticated;
grant select, insert, update on public.ltv_funders to authenticated;
revoke all on function public.ltv_role(), public.ltv_is_admin(), public.ltv_can_edit(), public.ltv_my_role(), public.ltv_claim_first_owner(),
  public.ltv_admin_grant(text, text), public.ltv_admin_team(), public.ltv_track(text, text, text, text, text),
  public.ltv_enquire(text, text, text, text, text, int, date, text) from public;
grant execute on function public.ltv_track(text, text, text, text, text), public.ltv_enquire(text, text, text, text, text, int, date, text) to anon, authenticated;
grant execute on function public.ltv_is_admin(), public.ltv_can_edit(), public.ltv_role(), public.ltv_my_role(), public.ltv_claim_first_owner(),
  public.ltv_admin_grant(text, text), public.ltv_admin_team() to authenticated;

-- ---------- seed: 25 funders (updates the facts, keeps your pipeline stage and notes) ----------
insert into public.ltv_funders (id, rank, name, region, scope, ticket, min_usd, max_usd, kind, strings, strings_label, arm, pros, cons,
  deadline_type, deadline, link, link_status, lists, flag, repayable, default_in_stack)
select id, rank, name, region, scope, ticket, min_usd, max_usd, kind, strings, strings_label, arm, pros, cons,
  deadline_type, deadline, link, link_status, lists, flag, repayable, default_in_stack
from jsonb_to_recordset($seed$__FUNDERS_JSON__$seed$::jsonb) as x(id text, rank int, name text, region text, scope text, ticket text,
  min_usd numeric, max_usd numeric, kind text, strings int, strings_label text, arm text, pros text, cons text,
  deadline_type text, deadline text, link text, link_status text, lists text, flag text, repayable boolean, default_in_stack boolean)
on conflict (id) do update set rank = excluded.rank, name = excluded.name, region = excluded.region, scope = excluded.scope,
  ticket = excluded.ticket, min_usd = excluded.min_usd, max_usd = excluded.max_usd, kind = excluded.kind, strings = excluded.strings,
  strings_label = excluded.strings_label, arm = excluded.arm, pros = excluded.pros, cons = excluded.cons,
  deadline_type = excluded.deadline_type, deadline = excluded.deadline, link = excluded.link, link_status = excluded.link_status,
  lists = excluded.lists, flag = excluded.flag, repayable = excluded.repayable, default_in_stack = excluded.default_in_stack;

notify pgrst, 'reload schema';
