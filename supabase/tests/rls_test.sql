-- Each check raises an exception if it fails. Run after auth_stub.sql and schema.sql.
create schema if not exists t;
grant usage on schema t to anon, authenticated;
create or replace function t.ok(c boolean, what text) returns void language plpgsql as $$ begin if not coalesce(c, false) then raise exception 'FAIL: %', what; end if; raise notice 'pass: %', what; end $$;
create or replace function t.as_user(u text) returns void language plpgsql as $$ begin perform set_config('request.jwt.claim.sub', coalesce(u, ''), false); end $$;
grant execute on all functions in schema t to anon, authenticated;

-- anon
set role anon;
select t.as_user(null);
select t.ok((public.ltv_track('device_test_01', 'huts', 'en', 'Zimbabwe', 'Harare'))->>'ok' = 'true', 'anon can record a visit');
select t.ok((public.ltv_track('device_test_01', 'huts', 'en', 'Zimbabwe', 'Harare'))->>'dup' = 'true', 'same visit within the hour is not counted twice');
select t.ok((public.ltv_track('bad id!', 'huts'))->>'ok' = 'false', 'bad device id is refused');
select t.ok((public.ltv_enquire('device_test_01', 'Rudo', 'rudo@example.org', 'school', 'We would like to visit with 30 pupils.', 30, null, 'Zimbabwe'))->>'ok' = 'true', 'anon can send an enquiry');
select t.ok((public.ltv_enquire('device_test_01', 'Spam', 'x@example.org', 'other', 'buy now https://spam.example'))->>'why' = 'links', 'links are blocked');
select t.ok((public.ltv_enquire('device_test_01', 'Rudo', 'not-an-email', 'school', 'Hello'))->>'why' = 'invalid', 'bad email is refused politely');
select t.ok((public.ltv_enquire('device_test_01', 'Rudo', 'r@example.org', 'hacking', 'Hello'))->>'why' = 'invalid', 'unknown kind is refused politely');
do $$ begin perform 1 from public.ltv_enquiries; raise exception 'FAIL: anon read enquiries'; exception when insufficient_privilege then raise notice 'pass: anon cannot read enquiries'; end $$;
do $$ begin perform 1 from public.ltv_funders; raise exception 'FAIL: anon read funders'; exception when insufficient_privilege then raise notice 'pass: anon cannot read funders'; end $$;
do $$ begin insert into public.ltv_visits (device_id, area) values ('device_test_02', 'huts'); raise exception 'FAIL: anon inserted directly'; exception when insufficient_privilege then raise notice 'pass: anon cannot insert directly'; end $$;
do $$ begin perform public.ltv_claim_first_owner(); raise exception 'FAIL: anon ran claim'; exception when insufficient_privilege then raise notice 'pass: anon cannot claim owner'; end $$;
reset role;

-- signed in, not on the team
set role authenticated;
select t.as_user('00000000-0000-0000-0000-00000000000c');
select t.ok(public.ltv_my_role() is null, 'stranger has no role');
select t.ok((select count(*) from public.ltv_enquiries) = 0, 'stranger sees 0 enquiries');
select t.ok((select count(*) from public.ltv_funders) = 0, 'stranger sees 0 funders');
do $$ begin perform public.ltv_admin_grant('stranger@example.org', 'owner'); raise exception 'FAIL: stranger granted'; exception when raise_exception then raise notice 'pass: stranger cannot grant roles'; end $$;
reset role;

-- first owner
set role authenticated;
select t.as_user('00000000-0000-0000-0000-00000000000a');
select t.ok(public.ltv_claim_first_owner() = 'owner', 'first account claims owner');
select t.ok((select count(*) from public.ltv_funders) = 25, 'owner sees the 25 seeded funders');
select t.ok((select count(*) from public.ltv_enquiries) = 1, 'owner sees the enquiry');
update public.ltv_funders set stage = 'contacted', ask_usd = 50000, next_step = 'Call embassy', next_date = '2026-12-15' where id = 'afcp';
select t.ok((select stage from public.ltv_funders where id = 'afcp') = 'contacted', 'owner moves a funder along the pipeline');
update public.ltv_enquiries set status = 'replied' where email = 'rudo@example.org';
select t.ok((select status from public.ltv_enquiries where email = 'rudo@example.org') = 'replied', 'owner marks an enquiry replied');
do $$ begin update public.ltv_enquiries set email = 'changed@example.org'; raise exception 'FAIL: owner rewrote an email'; exception when insufficient_privilege then raise notice 'pass: enquiry contact details cannot be rewritten'; end $$;
select t.ok(public.ltv_admin_grant('helper@example.org', 'viewer') = 'viewer', 'owner adds a viewer by email');
select t.ok(public.ltv_admin_grant('nobody@example.org', 'viewer') = 'no_account', 'unknown email reports no_account');
select t.ok((select count(*) from public.ltv_admin_team()) = 2, 'team lists 2 people');
reset role;

-- second claim and viewer limits
set role authenticated;
select t.as_user('00000000-0000-0000-0000-00000000000c');
select t.ok(public.ltv_claim_first_owner() = 'taken', 'a second claim is refused');
reset role;
set role authenticated;
select t.as_user('00000000-0000-0000-0000-00000000000b');
select t.ok(public.ltv_my_role() = 'viewer', 'helper is a viewer');
select t.ok((select count(*) from public.ltv_funders) = 25, 'viewer can read funders');
update public.ltv_funders set stage = 'declined' where id = 'afcp';
select t.ok((select stage from public.ltv_funders where id = 'afcp') = 'contacted', 'viewer cannot change the pipeline');
reset role;

-- re-running the schema keeps the pipeline work
\i_rerun
