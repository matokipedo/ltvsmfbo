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
from jsonb_to_recordset($seed$[{"rank": 1, "id": "afcp", "name": "U.S. Ambassadors Fund for Cultural Preservation (AFCP)", "region": "U.S. Embassy Harare", "scope": "Zimbabwe", "ticket": "US$25K–$500K (up to $475K given in Zimbabwe, Great Zimbabwe)", "min_usd": 25000, "max_usd": 500000, "kind": "Grant", "strings": 4, "strings_label": "Moderate–high", "arm": "Heritage trust", "pros": "Strongest record of large cultural-preservation grants inside Zimbabwe; non-repayable; usually no cost-share.", "cons": "Long federal approval cycle; won't fund purely commercial hotel or restaurant building. Needs SAM.gov registration.", "deadline_type": "Annual cycle", "deadline": "Usually early March (next likely Mar 2027, confirm)", "link": "https://eca.state.gov/cultural-heritage-center/ambassadors-fund-cultural-preservation", "link_status": "Not re-checked", "lists": "A, C", "flag": "Ranges differ: list A says $10K–$500K+ (mixed with Public Diplomacy grants); list C says $25K–$500K. List C's link points to the Tanzania embassy page, not Harare.", "repayable": false, "default_in_stack": true}, {"rank": 2, "id": "canex", "name": "Afreximbank Creative Africa Nexus (CANEX)", "region": "Pan-African (HQ Cairo)", "scope": "Pan-African", "ticket": "Multi-million facility (part of a US$2B 2024–27 creative-industries commitment)", "min_usd": null, "max_usd": null, "kind": "Blended finance (debt, equity, co-finance)", "strings": 5, "strings_label": "High", "arm": "Hospitality enterprise", "pros": "The only funder on any list that can carry a US$1.2M+ build; targets African creative venues and cultural tourism.", "cons": "Mostly repayable money, not a grant. Needs bankable feasibility, revenue model (7-year breakeven) and Deal Room pitch readiness.", "deadline_type": "Partner or pitch", "deadline": "Pitch through CANEX Deal Room; no fixed date in source", "link": "https://www.afreximbank.com/", "link_status": "Not re-checked", "lists": "A", "flag": "", "repayable": true, "default_in_stack": true}, {"rank": 3, "id": "ggp", "name": "Japan Grassroots Human Security grant (GGP)", "region": "Embassy of Japan, Harare", "scope": "Zimbabwe", "ticket": "Up to ¥10M, about $90,909 at 2019 rates", "min_usd": null, "max_usd": 90909, "kind": "Grant", "strings": 3, "strings_label": "Medium", "arm": "Heritage trust", "pros": "Apply any time; covers building materials and labour, which few others do.", "cons": "Needs a registered non-profit with 2+ years in the field; individuals and businesses not eligible.", "deadline_type": "Rolling", "deadline": "Rolling, apply any time", "link": "https://www.mofa.go.jp/files/100198568.pdf", "link_status": "Checked Nov 28, 2026 (list C)", "lists": "B, C", "flag": "Dollar figure uses a 2019 yen rate; today's value may differ.", "repayable": false, "default_in_stack": true}, {"rank": 4, "id": "ifcd", "name": "UNESCO International Fund for Cultural Diversity (IFCD)", "region": "Global (Paris)", "scope": "Global", "ticket": "Up to US$100K over 12–24 months", "min_usd": null, "max_usd": 100000, "kind": "Grant", "strings": 3, "strings_label": "Moderate", "arm": "Heritage trust", "pros": "Prestige that unlocks co-funding; non-repayable; fits youth music, studio and cultural-entrepreneurship training.", "cons": "Very competitive (about 12 projects a year, ~175 since 2010); no money for buildings alone.", "deadline_type": "Annual cycle", "deadline": "Annual call; Zimbabwe National Commission for UNESCO pre-selects first", "link": "https://www.unesco.org/creativity/es/articles/ya-esta-abierta-la-convocatoria-de-solicitudes-de-financiacion-para-2026-del-fondo-internacional?hub=10004", "link_status": "From list C (2026 call page, Spanish)", "lists": "A, C", "flag": "", "repayable": false, "default_in_stack": true}, {"rank": 5, "id": "segal", "name": "Segal Family Foundation (SFF)", "region": "U.S. / Sub-Saharan Africa", "scope": "Sub-Saharan Africa", "ticket": "US$5K–$125K, median ~$30K (list B) vs $10K–$300K (list A)", "min_usd": 5000, "max_usd": 125000, "kind": "Unrestricted grant", "strings": 1, "strings_label": "Very low", "arm": "Both arms", "pros": "Closest thing to no-strings money: multi-year, unrestricted operating support, light reporting.", "cons": "Invitation or referral only; you need a warm intro from a current SFF partner.", "deadline_type": "Invite or referral", "deadline": "No open call; referral only", "link": "https://www.segalfamilyfoundation.org/who-we-are/faq/", "link_status": "Checked Nov 28, 2026 (list C)", "lists": "A, B, C", "flag": "CONFLICT: list A says $10K–$300K with an active Zimbabwe portfolio; lists B and C say $5K–$125K, median ~$30K. One cited source says SFF focuses on East Africa. Confirm Zimbabwe is in scope before chasing a referral.", "repayable": false, "default_in_stack": false}, {"rank": 6, "id": "wmf", "name": "World Monuments Fund, World Monuments Watch", "region": "Global (HQ New York City)", "scope": "Global", "ticket": "US$2,500 Watch Day grant; $50K–$500K+ leveraged if listed", "min_usd": 2500, "max_usd": 500000, "kind": "Grant + leveraged funding", "strings": 3, "strings_label": "Moderate", "arm": "Heritage trust", "pros": "Global media visibility; Watch listing has historically leveraged 2x+ outside funding.", "cons": "Biennial nominations; must be a public-interest heritage partnership around the Domboshava rock art, not a private development.", "deadline_type": "Annual cycle", "deadline": "Biennial Watch nomination", "link": "https://www.wmf.org/", "link_status": "Not re-checked", "lists": "A", "flag": "The $50K–$500K only follows if Domboshava is selected for the Watch.", "repayable": false, "default_in_stack": false}, {"rank": 7, "id": "culturefund", "name": "EU + Culture Fund of Zimbabwe Trust (CreativeACTIONs 2)", "region": "EU Delegation / Harare", "scope": "Zimbabwe", "ticket": "US$9K–$35K+ per cycle", "min_usd": 9000, "max_usd": 35000, "kind": "Grant", "strings": 3, "strings_label": "Moderate", "arm": "Programmes", "pros": "Run locally in Harare; quicker payout than UN agencies; built for trusts running youth arts festivals and creative hubs.", "cons": "Too small for the huts. Best for the Schools Arts Festival, studio gear or youth workshops. EU procurement and audit rules.", "deadline_type": "Annual cycle", "deadline": "Per call cycle; must align with NDS2 (2026–30)", "link": "https://www.culturefund.org.zw/", "link_status": "Not re-checked", "lists": "A", "flag": "", "repayable": false, "default_in_stack": true}, {"rank": 8, "id": "avf", "name": "African Visionary Fund", "region": "Sub-Saharan Africa", "scope": "Sub-Saharan Africa", "ticket": "Varies", "min_usd": null, "max_usd": null, "kind": "Unrestricted grant", "strings": 2, "strings_label": "Low", "arm": "Both arms", "pros": "Flexible, unrestricted money; covers livelihoods and education.", "cons": "Must be African-founded, African-led and registered; competitive.", "deadline_type": "Annual cycle", "deadline": "Grant cycles (cycle 3 referenced)", "link": "https://africanvisionary.org/", "link_status": "Checked Nov 28, 2026 (list C)", "lists": "B, C", "flag": "", "repayable": false, "default_in_stack": false}, {"rank": 9, "id": "princeclaus", "name": "Prince Claus Fund (Seed Awards and partnerships)", "region": "Netherlands / Global", "scope": "Global", "ticket": "€5K Seed Awards; €10K–€50K for partner initiatives", "min_usd": 5000, "max_usd": 50000, "kind": "Grant", "strings": 1, "strings_label": "Very low", "arm": "Programmes", "pros": "Near-total creative freedom; long history with Zimbabwean culture (Amakhosi, Book Café, ZIBF).", "cons": "Small awards; Seed Awards go to individuals, not infrastructure.", "deadline_type": "Annual cycle", "deadline": "Per programme call", "link": "https://princeclausfund.org/", "link_status": "Not re-checked", "lists": "A", "flag": "Amounts are in euros; the stack counts them roughly 1:1 with dollars.", "repayable": false, "default_in_stack": false}, {"rank": 10, "id": "acf", "name": "African Culture Fund (ACF)", "region": "Pan-African (HQ Bamako)", "scope": "Pan-African", "ticket": "US$5K–$50K per call", "min_usd": 5000, "max_usd": 50000, "kind": "Grant", "strings": 2, "strings_label": "Low–moderate", "arm": "Programmes", "pros": "Made by African artists for African cultural operators; simpler forms than Western donors; fits school exchanges at the village.", "cons": "Sized for programmes, festivals and residencies, not construction.", "deadline_type": "Annual cycle", "deadline": "Per Call for Projects", "link": "https://www.africanculturefund.net/", "link_status": "Not re-checked", "lists": "A", "flag": "", "repayable": false, "default_in_stack": false}, {"rank": 11, "id": "afd", "name": "Agence Française de Développement / French Embassy", "region": "France / Zimbabwe", "scope": "Zimbabwe", "ticket": "Large (e.g. €4M for Great Zimbabwe)", "min_usd": null, "max_usd": null, "kind": "Bilateral grant / loan", "strings": 5, "strings_label": "High", "arm": "Heritage trust", "pros": "Actively funds heritage tourism in Zimbabwe; prioritises youth and women's jobs through tourism.", "cons": "Works government-to-government or via big agencies like UNOPS; a new-build village is a harder sell than a World Heritage Site.", "deadline_type": "Partner or pitch", "deadline": "No open call; partnership route", "link": "https://www.afd.fr/fr/actualites/communique-de-presse/government-zimbabwe-partners-afd-launch-great-zimbabwe-development-project", "link_status": "From list C", "lists": "C", "flag": "", "repayable": false, "default_in_stack": false}, {"rank": 12, "id": "pd", "name": "U.S. Embassy Harare Public Diplomacy grants", "region": "U.S. Embassy Harare", "scope": "Zimbabwe", "ticket": "US$5K–$54K", "min_usd": 5000, "max_usd": 54000, "kind": "Grant", "strings": 3, "strings_label": "Moderate", "arm": "Programmes", "pros": "Easier to win than AFCP; youth and exchange angles fit.", "cons": "Too small for building; some funds need U.S. exchange alumni; U.S. visibility required.", "deadline_type": "Annual cycle", "deadline": "Annual notice on grants.gov", "link": "https://www.grants.gov/search-results-detail/361884", "link_status": "From list C", "lists": "A, C", "flag": "Ranges differ: list A says $10K–$54K, list C says $5K–$35K.", "repayable": false, "default_in_stack": false}, {"rank": 13, "id": "firelight", "name": "Firelight Foundation", "region": "12 African countries", "scope": "Sub-Saharan Africa", "ticket": "Varies", "min_usd": null, "max_usd": null, "kind": "Grant", "strings": 3, "strings_label": "Medium", "arm": "Programmes", "pros": "Community-led, power-sharing approach; has backed Zimbabwean youth groups.", "cons": "Only child and youth work.", "deadline_type": "Invite or referral", "deadline": "Letter of inquiry when open", "link": "https://www.firelightfoundation.org/about/about", "link_status": "Checked Nov 28, 2026 (list C)", "lists": "B, C", "flag": "", "repayable": false, "default_in_stack": false}, {"rank": 14, "id": "ssh", "name": "U.S. Embassy Special Self-Help fund (SSH)", "region": "U.S. Embassy Harare", "scope": "Zimbabwe", "ticket": "US$2K–$10K, under 12 months", "min_usd": 2000, "max_usd": 10000, "kind": "Grant", "strings": 3, "strings_label": "Medium", "arm": "Heritage trust", "pros": "Quick and made for village projects.", "cons": "Small; the community must contribute cash, labour or materials; individuals and businesses excluded.", "deadline_type": "Annual cycle", "deadline": "Annual embassy call", "link": "https://zw.usembassy.gov/the-ambassadors-special-self-help-ssh/", "link_status": "Checked Nov 28, 2026 (list C)", "lists": "B, C", "flag": "", "repayable": false, "default_in_stack": false}, {"rank": 15, "id": "nacz", "name": "National Arts Council of Zimbabwe (NACZ)", "region": "Zimbabwe", "scope": "Zimbabwe", "ticket": "About US$3K–$10K (incl. via Lotteries)", "min_usd": 3000, "max_usd": 10000, "kind": "Grant", "strings": null, "strings_label": "Not stated", "arm": "Programmes", "pros": "Local traction that global funders look for; can pay to document the 55 hut designs or studio gear.", "cons": "Small; registration with NACZ comes first.", "deadline_type": "Rolling", "deadline": "Register first, then local calls", "link": "https://www.natartszim.org/", "link_status": "Not re-checked", "lists": "C", "flag": "", "repayable": false, "default_in_stack": false}, {"rank": 16, "id": "globalgiving", "name": "GlobalGiving Accelerator", "region": "Worldwide", "scope": "Global", "ticket": "Raise $5K+ from 40+ donors to join", "min_usd": 5000, "max_usd": null, "kind": "Crowdfunding", "strings": 2, "strings_label": "Low", "arm": "Heritage trust", "pros": "Fits a crowdsourcing approach; permanent fundraising page; diaspora in NYC/NJ can give easily.", "cons": "You raise the money yourself.", "deadline_type": "Rolling", "deadline": "Accelerator cohorts; see site", "link": "https://www.globalgiving.org/accelerator/", "link_status": "Checked Nov 28, 2026 (list C)", "lists": "B, C", "flag": "", "repayable": false, "default_in_stack": false}, {"rank": 17, "id": "tef", "name": "Tony Elumelu Foundation", "region": "All 54 African countries", "scope": "Pan-African", "ticket": "US$5K seed capital", "min_usd": 5000, "max_usd": 5000, "kind": "Non-refundable seed", "strings": 2, "strings_label": "Low", "arm": "Hospitality enterprise", "pros": "No equity taken; includes training; good for the hospitality business.", "cons": "Small.", "deadline_type": "Annual cycle", "deadline": "2026 window ran Jan 1–Mar 1; next likely Jan 2027 (confirm)", "link": "https://www.tefconnect.com/", "link_status": "Checked Nov 28, 2026 (list C)", "lists": "B, C", "flag": "", "repayable": false, "default_in_stack": false}, {"rank": 18, "id": "echoing", "name": "Echoing Green Fellowship", "region": "Global (NYC)", "scope": "Global", "ticket": "US$100K stipend over 18 months", "min_usd": 100000, "max_usd": 100000, "kind": "Fellowship", "strings": 3, "strings_label": "Medium", "arm": "Both arms", "pros": "Large, plus a leadership network.", "cons": "Funds a leader, not a project; very competitive; for-profits get recoverable grants.", "deadline_type": "Annual cycle", "deadline": "Annual fellowship cycle", "link": "https://echoinggreen.org/fellowship/", "link_status": "Checked Nov 28, 2026 (list C)", "lists": "B, C", "flag": "", "repayable": false, "default_in_stack": false}, {"rank": 19, "id": "gefsgp", "name": "GEF Small Grants Programme, Zimbabwe (UNDP)", "region": "UNDP Harare", "scope": "Zimbabwe", "ticket": "$8.1M across 215 projects since 1994", "min_usd": null, "max_usd": null, "kind": "Grant", "strings": 4, "strings_label": "Medium–high", "arm": "Heritage trust", "pros": "Harare office and a long village-level record.", "cons": "Environment, land and agroecology only; co-finance expected. Could only fit conservation trails.", "deadline_type": "Annual cycle", "deadline": "Periodic calls (one published Oct 2025)", "link": "https://sgp.undp.org/component/countrypages/?view=countrypage&country=121", "link_status": "Checked Nov 28, 2026 (list C)", "lists": "B, C", "flag": "", "repayable": false, "default_in_stack": false}, {"rank": 20, "id": "gfcf", "name": "Global Fund for Community Foundations", "region": "Worldwide", "scope": "Global", "ticket": "Small grants", "min_usd": null, "max_usd": null, "kind": "Grant", "strings": 2, "strings_label": "Low–medium", "arm": "Programmes", "pros": "Puts decisions in community hands.", "cons": "Small and narrow: for groups building local giving.", "deadline_type": "Annual cycle", "deadline": "See site", "link": "https://globalfundcommunityfoundations.org/what-we-do/grants/", "link_status": "Checked Nov 28, 2026 (list C)", "lists": "C", "flag": "", "repayable": false, "default_in_stack": false}, {"rank": 21, "id": "usadf", "name": "U.S. African Development Foundation (USADF)", "region": "Africa", "scope": "Pan-African", "ticket": "Up to US$250K", "min_usd": null, "max_usd": 250000, "kind": "Grant", "strings": 3, "strings_label": "Medium", "arm": "Hospitality enterprise", "pros": "Large grants for African-led enterprises.", "cons": "Unstable: staff placed on leave several times in 2025–26; court fights over shutdown; GAO fraud-risk report.", "deadline_type": "Unstable", "deadline": "Agency operations disrupted; don't plan around it", "link": "https://www.usadf.gov/", "link_status": "Checked Nov 28, 2026 (list C)", "lists": "B, C", "flag": "UNSTABLE: treat as upside only, never as part of the core stack.", "repayable": false, "default_in_stack": false}, {"rank": 22, "id": "mastercard", "name": "Mastercard Foundation (Young Africa Works)", "region": "Africa", "scope": "Pan-African", "ticket": "Very large (e.g. $200M for Uganda)", "min_usd": null, "max_usd": null, "kind": "Partner programme", "strings": 5, "strings_label": "High", "arm": "Programmes", "pros": "Huge scale; youth jobs.", "cons": "Only through established partner organisations.", "deadline_type": "Partner or pitch", "deadline": "Via partners only", "link": "https://mastercardfdn.org/en/program-development-guide/", "link_status": "Checked Nov 28, 2026 (list C)", "lists": "B, C", "flag": "", "repayable": false, "default_in_stack": false}, {"rank": 23, "id": "worldbank", "name": "World Bank / IFC tourism projects", "region": "Global / Africa", "scope": "Global", "ticket": "Large, via government", "min_usd": null, "max_usd": null, "kind": "Sovereign loan / grant", "strings": 5, "strings_label": "High", "arm": "Hospitality enterprise", "pros": "Could cover everything if folded into a national tourism plan.", "cons": "Lends to governments; you'd need the Ministry of Tourism; recent regional projects aren't cultural villages.", "deadline_type": "Partner or pitch", "deadline": "Via government only", "link": "https://www.worldbank.org/en/country/zimbabwe", "link_status": "Not re-checked", "lists": "C", "flag": "", "repayable": false, "default_in_stack": false}, {"rank": 24, "id": "ifad", "name": "IFAD", "region": "Rural Zimbabwe", "scope": "Zimbabwe", "ticket": "$197M across 9 projects", "min_usd": null, "max_usd": null, "kind": "Government programme", "strings": 5, "strings_label": "High", "arm": "Programmes", "pros": "Big farming and irrigation money.", "cons": "No direct grants; you'd join a government programme as a sub-partner. Weak fit for a cultural village.", "deadline_type": "Partner or pitch", "deadline": "Via government programmes", "link": "https://www.ifad.org/en/w/countries/zimbabwe", "link_status": "Checked Nov 28, 2026 (list C)", "lists": "B, C", "flag": "", "repayable": false, "default_in_stack": false}, {"rank": 25, "id": "aktc", "name": "Aga Khan Trust for Culture", "region": "Global (Africa/Asia)", "scope": "Global", "ticket": "Technical help, restoration, some grants", "min_usd": null, "max_usd": null, "kind": "Technical + grant", "strings": 4, "strings_label": "High", "arm": "Heritage trust", "pros": "Strong cultural and architectural lens.", "cons": "Focus on Islamic architecture and restoration; no open calls. Unclear fit.", "deadline_type": "Partner or pitch", "deadline": "No open calls", "link": "https://www.akdn.org/", "link_status": "Not re-checked", "lists": "C", "flag": "", "repayable": false, "default_in_stack": false}]$seed$::jsonb) as x(id text, rank int, name text, region text, scope text, ticket text,
  min_usd numeric, max_usd numeric, kind text, strings int, strings_label text, arm text, pros text, cons text,
  deadline_type text, deadline text, link text, link_status text, lists text, flag text, repayable boolean, default_in_stack boolean)
on conflict (id) do update set rank = excluded.rank, name = excluded.name, region = excluded.region, scope = excluded.scope,
  ticket = excluded.ticket, min_usd = excluded.min_usd, max_usd = excluded.max_usd, kind = excluded.kind, strings = excluded.strings,
  strings_label = excluded.strings_label, arm = excluded.arm, pros = excluded.pros, cons = excluded.cons,
  deadline_type = excluded.deadline_type, deadline = excluded.deadline, link = excluded.link, link_status = excluded.link_status,
  lists = excluded.lists, flag = excluded.flag, repayable = excluded.repayable, default_in_stack = excluded.default_in_stack;

notify pgrst, 'reload schema';
