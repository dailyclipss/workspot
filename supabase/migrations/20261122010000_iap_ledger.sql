begin;

create table if not exists public.iap_transactions (
  transaction_id text primary key,
  original_transaction_id text,
  user_id uuid references auth.users(id) on delete set null,
  product_id text not null,
  environment text not null check (environment in ('Sandbox', 'Production')),
  created_at timestamptz default now(),
  revoked_at timestamptz
);

create index if not exists iap_transactions_sandbox_user_idx
  on public.iap_transactions (user_id) where environment = 'Sandbox';

alter table public.iap_transactions enable row level security;
revoke all on public.iap_transactions from public, anon, authenticated;
grant all on public.iap_transactions to service_role;

do $$
begin
  if exists (
    select 1 from pg_catalog.pg_policies
    where schemaname = 'public' and tablename = 'iap_transactions'
  ) then
    raise exception 'iap_ledger: unexpected policies exist on public.iap_transactions';
  end if;
end;
$$;

-- Existing credits must be represented before the RPC replaces direct inserts.
do $$
begin
  if exists (
    select 1 from public.listing_entitlements
    where source = 'apple_iap'
      and (apple_transaction_id is null or product_id is null
           or environment is null or environment not in ('Sandbox', 'Production'))
  ) then
    raise exception 'iap_ledger: existing Apple credits have incomplete transaction metadata';
  end if;
  if exists (
    select 1
    from public.listing_entitlements e
    join public.iap_transactions t on t.transaction_id = e.apple_transaction_id
    where e.source = 'apple_iap'
      and (t.user_id is distinct from e.user_id
           or t.product_id is distinct from e.product_id
           or t.environment is distinct from e.environment)
  ) then
    raise exception 'iap_ledger: existing transaction ownership or metadata conflicts with ledger';
  end if;
end;
$$;

insert into public.iap_transactions (
  transaction_id, original_transaction_id, user_id, product_id, environment, created_at
)
select apple_transaction_id, apple_original_transaction_id, user_id, product_id,
       environment, created_at
from public.listing_entitlements
where source = 'apple_iap'
on conflict (transaction_id) do nothing;

create or replace function public.claim_iap_credit(
  p_user_id pg_catalog.uuid,
  p_transaction_id pg_catalog.text,
  p_original_transaction_id pg_catalog.text,
  p_product_id pg_catalog.text,
  p_environment pg_catalog.text
)
returns pg_catalog.text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_inserted pg_catalog.text;
  v_owner pg_catalog.uuid;
  v_sandbox_count pg_catalog.int8;
begin
  if p_user_id is null or p_transaction_id is null or p_transaction_id = ''
     or p_product_id is null or p_environment is null then
    raise exception 'invalid_iap_claim';
  end if;

  if p_environment = 'Sandbox' then
    -- A fresh statement snapshot after the lock is necessary for the limit.
    if pg_catalog.current_setting('transaction_isolation') <> 'read committed' then
      raise exception 'sandbox_claim_requires_read_committed';
    end if;
    perform pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended('iap:sandbox:' || p_user_id::pg_catalog.text, 0)
    );
  end if;

  insert into public.iap_transactions (
    transaction_id, original_transaction_id, user_id, product_id, environment
  ) values (
    p_transaction_id, p_original_transaction_id, p_user_id, p_product_id, p_environment
  )
  on conflict (transaction_id) do nothing
  returning transaction_id into v_inserted;

  if v_inserted is not null then
    if p_environment = 'Sandbox' then
      select pg_catalog.count(*) into v_sandbox_count
      from public.iap_transactions
      where user_id = p_user_id and environment = 'Sandbox';
      if v_sandbox_count > 3 then
        raise exception 'sandbox_limit_reached';
      end if;
    end if;
    insert into public.listing_entitlements (
      user_id, source, product_id, apple_transaction_id,
      apple_original_transaction_id, environment, status
    ) values (
      p_user_id, 'apple_iap', p_product_id, p_transaction_id,
      p_original_transaction_id, p_environment, 'available'
    );
    return 'new';
  end if;

  select user_id into v_owner
  from public.iap_transactions
  where transaction_id = p_transaction_id;
  if v_owner = p_user_id then
    return 'same';
  end if;
  return 'other';
end;
$$;

revoke all on function public.claim_iap_credit(uuid, text, text, text, text)
  from public, anon, authenticated;
grant execute on function public.claim_iap_credit(uuid, text, text, text, text)
  to service_role;

do $$
declare
  v_owner pg_catalog.name;
begin
  select pg_catalog.pg_get_userbyid(proowner) into v_owner
  from pg_catalog.pg_proc
  where oid = 'public.claim_iap_credit(uuid,text,text,text,text)'::pg_catalog.regprocedure;
  if pg_catalog.pg_has_role('authenticated', v_owner, 'MEMBER')
     or pg_catalog.pg_has_role('anon', v_owner, 'MEMBER') then
    raise exception 'claim_iap_credit owner must not be assumable by API roles';
  end if;
end;
$$;

commit;
