-- Run only in a dedicated test database after 20261122010000_iap_ledger.sql.
-- The final exception reports every result and aborts this transaction.
begin;

create temp table iap_results (label text, passed boolean);

insert into auth.users (id, aud, role, email, raw_app_meta_data, raw_user_meta_data)
values
  ('00000000-0000-0000-0000-000000000b21', 'authenticated', 'authenticated', 'iap-a@test.invalid', '{}', '{}'),
  ('00000000-0000-0000-0000-000000000b22', 'authenticated', 'authenticated', 'iap-b@test.invalid', '{}', '{}');

set local role service_role;
select set_config('iap_test.new', public.claim_iap_credit(
  '00000000-0000-0000-0000-000000000b21', '99000000000000000001', '99000000000000000001',
  'az.workspot.app.listing_standard', 'Production'), true);
select set_config('iap_test.same', public.claim_iap_credit(
  '00000000-0000-0000-0000-000000000b21', '99000000000000000001', '99000000000000000001',
  'az.workspot.app.listing_standard', 'Production'), true);
select set_config('iap_test.other', public.claim_iap_credit(
  '00000000-0000-0000-0000-000000000b22', '99000000000000000001', '99000000000000000001',
  'az.workspot.app.listing_standard', 'Production'), true);
select set_config('iap_test.sandbox1', public.claim_iap_credit(
  '00000000-0000-0000-0000-000000000b21', '99000000000000000011', null,
  'az.workspot.app.listing_standard', 'Sandbox'), true);
select set_config('iap_test.sandbox2', public.claim_iap_credit(
  '00000000-0000-0000-0000-000000000b21', '99000000000000000012', null,
  'az.workspot.app.listing_standard', 'Sandbox'), true);
select set_config('iap_test.sandbox3', public.claim_iap_credit(
  '00000000-0000-0000-0000-000000000b21', '99000000000000000013', null,
  'az.workspot.app.listing_standard', 'Sandbox'), true);
select set_config('iap_test.sandbox_retry', public.claim_iap_credit(
  '00000000-0000-0000-0000-000000000b21', '99000000000000000011', null,
  'az.workspot.app.listing_standard', 'Sandbox'), true);
do $$
begin
  begin
    perform public.claim_iap_credit(
      '00000000-0000-0000-0000-000000000b21', '99000000000000000014', null,
      'az.workspot.app.listing_standard', 'Sandbox');
    perform set_config('iap_test.sandbox4', 'unexpected success', true);
  exception when others then
    perform set_config('iap_test.sandbox4', sqlstate || ':' || sqlerrm, true);
  end;
end;
$$;
reset role;

insert into iap_results values
  ('new claim grants one credit', current_setting('iap_test.new') = 'new'
   and (select count(*) = 1 from public.listing_entitlements
        where apple_transaction_id = '99000000000000000001' and source = 'apple_iap'
          and user_id = '00000000-0000-0000-0000-000000000b21' and status = 'available')),
  ('same user retry does not duplicate credit', current_setting('iap_test.same') = 'same'
   and (select count(*) = 1 from public.listing_entitlements
        where apple_transaction_id = '99000000000000000001')),
  ('other user cannot claim', current_setting('iap_test.other') = 'other'),
  ('first three sandbox transactions succeed',
   current_setting('iap_test.sandbox1') = 'new' and current_setting('iap_test.sandbox2') = 'new'
   and current_setting('iap_test.sandbox3') = 'new'),
  ('sandbox retry is idempotent at limit', current_setting('iap_test.sandbox_retry') = 'same'),
  ('fourth sandbox transaction is rolled back',
   current_setting('iap_test.sandbox4') = 'P0001:sandbox_limit_reached'
   and not exists (select 1 from public.iap_transactions where transaction_id = '99000000000000000014')
   and not exists (select 1 from public.listing_entitlements where apple_transaction_id = '99000000000000000014')
   and (select count(*) = 3 from public.iap_transactions
        where user_id = '00000000-0000-0000-0000-000000000b21' and environment = 'Sandbox'));

delete from auth.users where id = '00000000-0000-0000-0000-000000000b21';
set local role service_role;
select set_config('iap_test.deleted_owner', public.claim_iap_credit(
  '00000000-0000-0000-0000-000000000b22', '99000000000000000001', '99000000000000000001',
  'az.workspot.app.listing_standard', 'Production'), true);
reset role;
insert into iap_results values
  ('deleted owner transaction remains reserved',
   current_setting('iap_test.deleted_owner') = 'other'
   and exists (select 1 from public.iap_transactions
               where transaction_id = '99000000000000000001' and user_id is null)
   and not exists (select 1 from public.listing_entitlements
                   where apple_transaction_id = '99000000000000000001'));

set local role authenticated;
do $$
begin
  begin
    perform transaction_id from public.iap_transactions limit 1;
    perform set_config('iap_test.auth_read', 'unexpected success', true);
  exception when insufficient_privilege then
    perform set_config('iap_test.auth_read', 'denied', true);
  end;
  begin
    perform public.claim_iap_credit(
      '00000000-0000-0000-0000-000000000b22', '99000000000000000021', null,
      'az.workspot.app.listing_standard', 'Production');
    perform set_config('iap_test.auth_execute', 'unexpected success', true);
  exception when insufficient_privilege then
    perform set_config('iap_test.auth_execute', 'denied', true);
  end;
end;
$$;
reset role;

set local role anon;
do $$
begin
  begin
    perform transaction_id from public.iap_transactions limit 1;
    perform set_config('iap_test.anon_read', 'unexpected success', true);
  exception when insufficient_privilege then
    perform set_config('iap_test.anon_read', 'denied', true);
  end;
  begin
    perform public.claim_iap_credit(
      '00000000-0000-0000-0000-000000000b22', '99000000000000000021', null,
      'az.workspot.app.listing_standard', 'Production');
    perform set_config('iap_test.anon_execute', 'unexpected success', true);
  exception when insufficient_privilege then
    perform set_config('iap_test.anon_execute', 'denied', true);
  end;
end;
$$;
reset role;

insert into iap_results values
  ('client roles cannot read ledger',
   current_setting('iap_test.auth_read') = 'denied' and current_setting('iap_test.anon_read') = 'denied'
   and not has_table_privilege('authenticated', 'public.iap_transactions', 'SELECT')
   and not has_table_privilege('anon', 'public.iap_transactions', 'SELECT')),
  ('client roles cannot execute claim',
   current_setting('iap_test.auth_execute') = 'denied' and current_setting('iap_test.anon_execute') = 'denied'
   and not has_function_privilege('authenticated', 'public.claim_iap_credit(uuid,text,text,text,text)', 'EXECUTE')
   and not has_function_privilege('anon', 'public.claim_iap_credit(uuid,text,text,text,text)', 'EXECUTE')
   and has_function_privilege('service_role', 'public.claim_iap_credit(uuid,text,text,text,text)', 'EXECUTE')),
  ('ledger uses RLS with no policies',
   (select relrowsecurity from pg_catalog.pg_class where oid = 'public.iap_transactions'::regclass)
   and not exists (select 1 from pg_catalog.pg_policies
                   where schemaname = 'public' and tablename = 'iap_transactions')),
  ('duplicate and sandbox race safeguards exist',
   exists (select 1 from pg_catalog.pg_constraint
           where conrelid = 'public.iap_transactions'::regclass and contype = 'p')
   and coalesce((select prosecdef and proconfig @> array['search_path=""']
                 and prosrc ilike '%on conflict (transaction_id) do nothing%'
                 and prosrc ilike '%pg_advisory_xact_lock%'
                 and prosrc ilike '%transaction_isolation%'
                 from pg_catalog.pg_proc
                 where oid = 'public.claim_iap_credit(uuid,text,text,text,text)'::regprocedure), false));

-- A real concurrency check requires two SQL sessions in a dedicated test DB:
-- Use an existing test user and unused transaction ID. In session A: BEGIN;
-- call claim_iap_credit for that ID, leaving A open. In session B: BEGIN;
-- call it for the same ID; B must block. ROLLBACK A; B must return 'new',
-- with exactly one credit visible in B. ROLLBACK B. Repeat with A committed
-- to verify B returns 'same'; clean up committed test fixtures afterwards.
-- Separately, prepare a test user with two committed sandbox ledger entries;
-- concurrently claim two different sandbox IDs. Only one may return 'new';
-- the other must raise sandbox_limit_reached. Clean up the fixtures afterwards.

do $$
declare
  v_results text;
begin
  select string_agg(label || ' = ' || coalesce(passed::text, 'false'), E'\n' order by label)
  into v_results from iap_results;
  raise exception E'IAP verification results:\n%', v_results;
end;
$$;
rollback;
