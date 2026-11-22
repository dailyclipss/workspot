-- Verification only: run after 20261122000000_listing_entitlements.sql in the SQL editor.
-- All fixtures and changes in this file are rolled back.
-- Use a dedicated test database: expire_listings temporarily updates every
-- overdue job in the database and holds locks until this transaction ends.
begin;

create temp table listing_results (label text, passed boolean, detail text);
grant all on listing_results to authenticated;
create temp table listing_job_ids (kind text primary key, id uuid not null);
grant select on listing_job_ids to authenticated;

create function pg_temp.check_result(p_label text, p_passed boolean, p_detail text default null)
returns void language sql as $$
  insert into listing_results values (p_label, coalesce(p_passed, false), p_detail);
$$;

create function pg_temp.expect_payment_required()
returns void language plpgsql as $$
begin
  begin
    perform public.create_listing('{"title":"second"}'::jsonb);
    perform pg_temp.check_result('second listing requires payment', false, 'call succeeded');
  exception when others then
    perform pg_temp.check_result(
      'second listing requires payment', sqlerrm = 'payment_required', sqlstate || ': ' || sqlerrm
    );
  end;
end;
$$;

insert into auth.users (id, aud, role, email, raw_app_meta_data, raw_user_meta_data)
values
  ('00000000-0000-0000-0000-000000000a11', 'authenticated', 'authenticated', 'listing-test@test.invalid', '{}', '{}'),
  ('00000000-0000-0000-0000-000000000a12', 'authenticated', 'authenticated', 'listing-admin@test.invalid', '{"role":"admin"}', '{}');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000a11","role":"authenticated"}', true);
set local role authenticated;

select pg_temp.check_result('first listing is free',
  (public.create_listing('{
    "title":"first",
    "has_vacancy":true,
    "listing_kind":"paid",
    "ad_status":"active",
    "is_active":true,
    "is_vip":true,
    "expires_at":"2099-01-01T00:00:00Z",
    "user_id":"00000000-0000-0000-0000-000000000a12"
  }'::jsonb)->>'listing_kind') = 'free');
select pg_temp.expect_payment_required();
reset role;

select pg_temp.check_result('first job is pending and client fields ignored',
  (select listing_kind = 'free' and ad_status = 'pending' and status = 'pending'
      and not is_active and not is_vip and published_at is null and expires_at is null
      and user_id = '00000000-0000-0000-0000-000000000a11'
      and owner_id = user_id and created_by = user_id
   from public.jobs where id = (select job_id from public.free_listing_usage
     where user_id = '00000000-0000-0000-0000-000000000a11')));
insert into listing_job_ids
select 'free', job_id from public.free_listing_usage
where user_id = '00000000-0000-0000-0000-000000000a11';

insert into public.listing_entitlements (user_id, source, product_id)
values ('00000000-0000-0000-0000-000000000a11', 'apple_iap', 'az.workspot.app.listing_standard');

set local role authenticated;
select pg_temp.check_result('user can read own credit',
  (select count(*) = 1 from public.listing_entitlements
   where user_id = '00000000-0000-0000-0000-000000000a11'));
select pg_temp.check_result('credit creates paid listing',
  (public.create_listing('{"title":"paid","has_vacancy":true}'::jsonb)->>'listing_kind') = 'paid');
select pg_temp.expect_payment_required();
reset role;

select pg_temp.check_result('credit consumed and linked',
  (select status = 'consumed' and consumed_at is not null and job_id is not null
      and exists (select 1 from public.jobs j where j.id = e.job_id and j.listing_kind = 'paid')
   from public.listing_entitlements e where user_id = '00000000-0000-0000-0000-000000000a11'));
insert into listing_job_ids
select 'paid', job_id from public.listing_entitlements
where user_id = '00000000-0000-0000-0000-000000000a11';

set local role authenticated;
update public.jobs
set title = 'updated', listing_kind = 'free', expires_at = '2099-01-01', published_at = '2099-01-01',
    package_type = 'forged', payment_reference = 'forged'
where id = (select id from listing_job_ids where kind = 'paid');
reset role;
select pg_temp.check_result('client cannot alter protected fields',
  (select j.title = 'updated' and j.listing_kind = 'paid' and j.expires_at is null and j.published_at is null
      and j.package_type is null and j.payment_reference is null
   from public.jobs j join public.listing_entitlements e on e.job_id = j.id
   where e.user_id = '00000000-0000-0000-0000-000000000a11'));

set local role authenticated;
insert into public.jobs (id, title, user_id, listing_kind, published_at, expires_at, package_type, payment_reference)
values ('00000000-0000-0000-0000-000000000a13', 'legacy direct insert',
        '00000000-0000-0000-0000-000000000a11', 'free', '2099-01-01', '2099-01-01',
        'forged', 'forged');
reset role;
select pg_temp.check_result('direct insert cannot set protected fields',
  (select listing_kind is null and published_at is null and expires_at is null
      and package_type is null and payment_reference is null
   from public.jobs where id = '00000000-0000-0000-0000-000000000a13'));

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000a12","role":"authenticated","app_metadata":{"role":"admin"}}', true);
set local role authenticated;
select pg_temp.check_result('other accounts cannot read credit',
  not exists (select 1 from public.listing_entitlements
              where user_id = '00000000-0000-0000-0000-000000000a11'));
select public.set_job_status_admin((select id from listing_job_ids where kind = 'paid'), 'active');
select public.set_job_status_admin((select id from listing_job_ids where kind = 'free'), 'active');
select public.set_job_status_admin('00000000-0000-0000-0000-000000000a13', 'active');
reset role;
select pg_temp.check_result('paid duration starts on approval',
  (select j.published_at is not null and j.expires_at = j.published_at + interval '29 days'
   from public.jobs j join public.listing_entitlements e on e.job_id = j.id
   where e.user_id = '00000000-0000-0000-0000-000000000a11'));
select pg_temp.check_result('free duration starts on approval',
  (select published_at is not null and expires_at = published_at + interval '14 days'
   from public.jobs where id = (select id from listing_job_ids where kind = 'free')));
select pg_temp.check_result('legacy listing has no expiry',
  (select listing_kind is null and expires_at is null
   from public.jobs where id = '00000000-0000-0000-0000-000000000a13'));

-- Advance the stored publication time to prove approval does not restart it.
select set_config('request.jwt.claims', '', true);
update public.jobs set published_at = now() - interval '1 day', expires_at = now() + interval '28 days'
where id = (select job_id from public.listing_entitlements
            where user_id = '00000000-0000-0000-0000-000000000a11');
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000a12","role":"authenticated","app_metadata":{"role":"admin"}}', true);
set local role authenticated;
select public.set_job_status_admin((select id from listing_job_ids where kind = 'paid'), 'approved');
reset role;
select pg_temp.check_result('reapproval does not extend expiry',
  (select j.published_at = now() - interval '1 day' and j.expires_at = now() + interval '28 days'
   from public.jobs j join public.listing_entitlements e on e.job_id = j.id
   where e.user_id = '00000000-0000-0000-0000-000000000a11'));

select set_config('request.jwt.claims', '', true);
update public.jobs set expires_at = now() - interval '1 second'
where id = (select id from listing_job_ids where kind = 'paid');
select public.expire_listings();
select pg_temp.check_result('expiry hides overdue job',
  (select ad_status = 'expired' and not is_active
   from public.jobs where id = (select id from listing_job_ids where kind = 'paid')));

delete from public.jobs
where id = (select job_id from public.free_listing_usage
            where user_id = '00000000-0000-0000-0000-000000000a11');
select pg_temp.check_result('usage survives job deletion',
  exists (select 1 from public.free_listing_usage
          where user_id = '00000000-0000-0000-0000-000000000a11'));
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000a11","role":"authenticated"}', true);
set local role authenticated;
select pg_temp.expect_payment_required();
reset role;

select pg_temp.check_result('free claim is protected by a primary key',
  exists (select 1 from pg_constraint where conrelid = 'public.free_listing_usage'::regclass
          and contype = 'p'));
select pg_temp.check_result('free claim handles conflicting concurrent inserts',
  (select prosrc ilike '%on conflict (user_id) do nothing%'
   from pg_proc where oid = 'public.create_listing(jsonb)'::regprocedure));
select pg_temp.check_result('clients cannot write usage or credits',
  not has_table_privilege('authenticated', 'public.free_listing_usage', 'INSERT,UPDATE,DELETE')
  and not has_table_privilege('authenticated', 'public.listing_entitlements', 'INSERT,UPDATE,DELETE'));

select * from listing_results;
select count(*) filter (where passed) as passed, count(*) filter (where not passed) as failed
from listing_results;
rollback;

-- Actual two-session race test (use a dedicated existing test account with no
-- jobs, usage or credits; both sessions must be able to SET ROLE authenticated):
-- A: BEGIN; set JWT claims for that account; SET LOCAL ROLE authenticated;
--    SELECT public.create_listing('{"title":"race A","has_vacancy":true}');
-- B: BEGIN; set the same claims and role; call create_listing with title race B.
--    B must wait for A's uncommitted usage row. ROLLBACK A; B then returns free.
-- B: ROLLBACK. This checks lock/wait and rollback behavior without persisting
-- fixtures; proving the committed winner requires a separate two-session test.
