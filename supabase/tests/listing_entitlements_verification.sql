-- Verification only: run after 20261122000000_listing_entitlements.sql.
-- Use a dedicated test database: expire_listings updates every overdue job
-- and holds locks until this transaction ends. All changes are rolled back.
begin;

create temp table listing_results (label text, passed boolean);

insert into auth.users (id, aud, role, email, raw_app_meta_data, raw_user_meta_data)
values
  ('00000000-0000-0000-0000-000000000a11', 'authenticated', 'authenticated', 'listing-test@test.invalid', '{}', '{}'),
  ('00000000-0000-0000-0000-000000000a12', 'authenticated', 'authenticated', 'listing-admin@test.invalid', '{"role":"admin"}', '{}'),
  ('00000000-0000-0000-0000-000000000a14', 'authenticated', 'authenticated', 'listing-anon@test.invalid', '{}', '{}');

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000a14","role":"authenticated","is_anonymous":true}', true);
set local role authenticated;
do $$
begin
  begin
    perform public.create_listing('{"title":"anonymous"}'::jsonb);
    perform set_config('workspot_test.anonymous', 'unexpected success', true);
  exception when others then
    perform set_config('workspot_test.anonymous', sqlstate || ':' || sqlerrm, true);
  end;
end;
$$;
reset role;
insert into listing_results values
  ('anonymous user rejected', current_setting('workspot_test.anonymous') = '42501:anonymous_not_allowed'),
  ('anonymous rejection did not claim free listing',
   not exists (select 1 from public.free_listing_usage where user_id = '00000000-0000-0000-0000-000000000a14'));

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000a11","role":"authenticated"}', true);
set local role authenticated;
select set_config('workspot_test.free', public.create_listing('{
  "title":"first",
  "listing_kind":"paid",
  "ad_status":"active",
  "is_active":true,
  "is_vip":true,
  "expires_at":"2099-01-01T00:00:00Z",
  "user_id":"00000000-0000-0000-0000-000000000a12"
}'::jsonb)::text, true);
do $$
begin
  begin
    perform public.create_listing('{"title":"second"}'::jsonb);
    perform set_config('workspot_test.before_credit', 'unexpected success', true);
  exception when others then
    perform set_config('workspot_test.before_credit', sqlstate || ':' || sqlerrm, true);
  end;
end;
$$;
reset role;
insert into listing_results values
  ('first listing is free', current_setting('workspot_test.free')::jsonb->>'listing_kind' = 'free'),
  ('second listing requires payment', current_setting('workspot_test.before_credit') = 'P0001:payment_required'),
  ('first listing is pending, inactive, non-VIP and ignores privileged input',
   coalesce((select listing_kind = 'free' and ad_status = 'pending' and status = 'pending'
      and not is_active and not is_vip and published_at is null and expires_at is null
      and user_id = '00000000-0000-0000-0000-000000000a11'
      from public.jobs where id = (current_setting('workspot_test.free')::jsonb->>'id')::uuid), false)),
  ('omitted has_vacancy defaults to true',
   coalesce((select has_vacancy = true from public.jobs
      where id = (current_setting('workspot_test.free')::jsonb->>'id')::uuid), false));

insert into public.listing_entitlements (user_id, source, product_id)
values ('00000000-0000-0000-0000-000000000a11', 'apple_iap', 'az.workspot.app.listing_standard');

set local role authenticated;
select set_config('workspot_test.own_credit', (
  select count(*)::text from public.listing_entitlements
  where user_id = '00000000-0000-0000-0000-000000000a11'), true);
select set_config('workspot_test.paid', public.create_listing('{"title":"paid"}'::jsonb)::text, true);
do $$
begin
  begin
    perform public.create_listing('{"title":"third"}'::jsonb);
    perform set_config('workspot_test.after_credit', 'unexpected success', true);
  exception when others then
    perform set_config('workspot_test.after_credit', sqlstate || ':' || sqlerrm, true);
  end;
end;
$$;
update public.jobs
set title = 'updated', listing_kind = 'free', expires_at = '2099-01-01', published_at = '2099-01-01'
where id = (current_setting('workspot_test.paid')::jsonb->>'id')::uuid;
insert into public.jobs (id, title, user_id, listing_kind, published_at, expires_at)
values ('00000000-0000-0000-0000-000000000a13', 'legacy direct insert',
        '00000000-0000-0000-0000-000000000a11', 'free', '2099-01-01', '2099-01-01');
reset role;

insert into listing_results values
  ('user can read own credit', current_setting('workspot_test.own_credit') = '1'),
  ('credit creates paid listing', current_setting('workspot_test.paid')::jsonb->>'listing_kind' = 'paid'),
  ('paid listing starts inactive',
   coalesce((select not is_active from public.jobs
      where id = (current_setting('workspot_test.paid')::jsonb->>'id')::uuid), false)),
  ('consumed credit cannot be reused', current_setting('workspot_test.after_credit') = 'P0001:payment_required'),
  ('credit is consumed and linked',
   coalesce((select status = 'consumed' and consumed_at is not null
      and job_id = (current_setting('workspot_test.paid')::jsonb->>'id')::uuid
      from public.listing_entitlements where user_id = '00000000-0000-0000-0000-000000000a11'), false)),
  ('client cannot update protected fields',
   coalesce((select title = 'updated' and listing_kind = 'paid' and expires_at is null and published_at is null
      from public.jobs where id = (current_setting('workspot_test.paid')::jsonb->>'id')::uuid), false)),
  ('client cannot set protected fields on direct insert',
   coalesce((select listing_kind is null and published_at is null and expires_at is null
      from public.jobs where id = '00000000-0000-0000-0000-000000000a13'), false));

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000a12","role":"authenticated","app_metadata":{"role":"admin"}}', true);
set local role authenticated;
select set_config('workspot_test.other_credit', (
  select count(*)::text from public.listing_entitlements
  where user_id = '00000000-0000-0000-0000-000000000a11'), true);
select public.set_job_status_admin((current_setting('workspot_test.paid')::jsonb->>'id')::uuid, 'active');
select public.activate_job_admin((current_setting('workspot_test.free')::jsonb->>'id')::uuid);
select public.set_job_status_admin('00000000-0000-0000-0000-000000000a13', 'active');
reset role;
insert into listing_results values
  ('other accounts cannot read credit', current_setting('workspot_test.other_credit') = '0'),
  ('paid duration starts on approval',
   coalesce((select published_at is not null and expires_at = published_at + interval '29 days'
      from public.jobs where id = (current_setting('workspot_test.paid')::jsonb->>'id')::uuid), false)),
  ('free duration starts on approval via activate_job_admin',
   coalesce((select published_at is not null and expires_at = published_at + interval '14 days'
      from public.jobs where id = (current_setting('workspot_test.free')::jsonb->>'id')::uuid), false)),
  ('legacy listing has no expiry',
   coalesce((select listing_kind is null and expires_at is null from public.jobs
      where id = '00000000-0000-0000-0000-000000000a13'), false));

select set_config('request.jwt.claims', '', true);
update public.jobs set published_at = now() - interval '1 day', expires_at = now() + interval '28 days'
where id = (current_setting('workspot_test.paid')::jsonb->>'id')::uuid;
select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000a12","role":"authenticated","app_metadata":{"role":"admin"}}', true);
set local role authenticated;
select public.set_job_status_admin((current_setting('workspot_test.paid')::jsonb->>'id')::uuid, 'approved');
reset role;
insert into listing_results values
  ('reapproval does not extend expiry',
   coalesce((select published_at = now() - interval '1 day' and expires_at = now() + interval '28 days'
      from public.jobs where id = (current_setting('workspot_test.paid')::jsonb->>'id')::uuid), false));

select set_config('request.jwt.claims', '', true);
update public.jobs set expires_at = now() - interval '1 second'
where id = (current_setting('workspot_test.paid')::jsonb->>'id')::uuid;
select public.expire_listings();
insert into listing_results values
  ('expiry hides overdue job',
   coalesce((select ad_status = 'expired' and not is_active from public.jobs
      where id = (current_setting('workspot_test.paid')::jsonb->>'id')::uuid), false));
delete from public.jobs where id = (current_setting('workspot_test.free')::jsonb->>'id')::uuid;
insert into listing_results values
  ('usage survives job deletion',
   exists (select 1 from public.free_listing_usage where user_id = '00000000-0000-0000-0000-000000000a11'));

select set_config('request.jwt.claims', '{"sub":"00000000-0000-0000-0000-000000000a11","role":"authenticated"}', true);
set local role authenticated;
do $$
begin
  begin
    perform public.create_listing('{"title":"after deletion"}'::jsonb);
    perform set_config('workspot_test.after_deletion', 'unexpected success', true);
  exception when others then
    perform set_config('workspot_test.after_deletion', sqlstate || ':' || sqlerrm, true);
  end;
end;
$$;
reset role;
insert into listing_results values
  ('job deletion does not restore free listing', current_setting('workspot_test.after_deletion') = 'P0001:payment_required'),
  ('free claim has a primary key',
   exists (select 1 from pg_constraint where conrelid = 'public.free_listing_usage'::regclass and contype = 'p')),
  ('free claim handles conflicting inserts',
   coalesce((select prosrc ilike '%on conflict (user_id) do nothing%'
      from pg_proc where oid = 'public.create_listing(jsonb)'::regprocedure), false)),
  ('clients cannot write usage or credits',
   not has_table_privilege('authenticated', 'public.free_listing_usage', 'INSERT,UPDATE,DELETE')
   and not has_table_privilege('authenticated', 'public.listing_entitlements', 'INSERT,UPDATE,DELETE')),
  ('create_listing has an empty search_path',
   coalesce((select prosecdef and proconfig @> array['search_path=""']
      from pg_proc where oid = 'public.create_listing(jsonb)'::regprocedure), false));

select * from listing_results;
select count(*) filter (where passed) as passed, count(*) filter (where not passed or passed is null) as failed
from listing_results;

-- Actual two-session race test (use a dedicated existing test account with no
-- jobs, usage or credits; both sessions must be able to SET ROLE authenticated):
-- A: BEGIN; set JWT claims for that account; SET LOCAL ROLE authenticated;
--    SELECT public.create_listing('{"title":"race A","has_vacancy":true}');
-- B: BEGIN; set the same claims and role; call create_listing with title race B.
--    B must wait for A's uncommitted usage row. ROLLBACK A; B then returns free.
-- B: ROLLBACK. This checks lock/wait and rollback behavior without persisting
-- fixtures; proving the committed winner requires a separate two-session test.
rollback;
