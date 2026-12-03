begin;

-- Account-level perks that are not tied to a single listing (reklamsiz).
create table if not exists public.user_perks (
  user_id uuid primary key references auth.users(id) on delete cascade,
  no_ads boolean not null default false,
  updated_at timestamptz not null default now()
);

alter table public.user_perks enable row level security;
revoke all on public.user_perks from public, anon, authenticated;
grant select on public.user_perks to authenticated;
grant all on public.user_perks to service_role;
drop policy if exists user_perks_select_own on public.user_perks;
create policy user_perks_select_own on public.user_perks
  for select to authenticated using (user_id = auth.uid());

-- One Apple transaction -> credits, VIP days on one job, or the no-ads perk,
-- all inside the same database transaction as the ledger row, so a retry can
-- never grant twice and a failed grant leaves no ledger row behind.
create or replace function public.claim_iap_product(
  p_user_id pg_catalog.uuid,
  p_transaction_id pg_catalog.text,
  p_original_transaction_id pg_catalog.text,
  p_product_id pg_catalog.text,
  p_environment pg_catalog.text,
  p_credits pg_catalog.int4,
  p_vip_days pg_catalog.int4,
  p_no_ads pg_catalog.bool,
  p_job_id pg_catalog.uuid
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
  v_i pg_catalog.int4;
begin
  if p_user_id is null or p_transaction_id is null or p_transaction_id = ''
     or p_product_id is null or p_environment is null
     or p_credits is null or p_credits < 0 or p_credits > 100
     or p_vip_days is null or p_vip_days < 0 or p_vip_days > 365
     or p_no_ads is null
     or (p_credits > 0)::pg_catalog.int4 + (p_vip_days > 0)::pg_catalog.int4
        + p_no_ads::pg_catalog.int4 <> 1 then
    raise exception 'invalid_iap_claim';
  end if;

  if p_environment = 'Sandbox' then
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
      if v_sandbox_count > 15 then
        raise exception 'sandbox_limit_reached';
      end if;
    end if;

    if p_credits > 0 then
      for v_i in 1 .. p_credits loop
        insert into public.listing_entitlements (
          user_id, source, product_id, apple_transaction_id,
          apple_original_transaction_id, environment, status
        ) values (
          p_user_id, 'apple_iap', p_product_id,
          case when v_i = 1 then p_transaction_id
               else p_transaction_id || '#' || v_i::pg_catalog.text end,
          p_original_transaction_id, p_environment, 'available'
        );
      end loop;
    elsif p_vip_days > 0 then
      if p_job_id is null then
        raise exception 'job_not_eligible';
      end if;
      update public.jobs
         set is_vip = true,
             vip_until = pg_catalog.greatest(
               coalesce(vip_until, pg_catalog.now()), pg_catalog.now()
             ) + pg_catalog.make_interval(days => p_vip_days),
             vip_expires_at = pg_catalog.greatest(
               coalesce(vip_expires_at, vip_until, pg_catalog.now()), pg_catalog.now()
             ) + pg_catalog.make_interval(days => p_vip_days)
       where id = p_job_id
         and user_id::pg_catalog.text = p_user_id::pg_catalog.text
         and coalesce(ad_status, '') not in ('rejected', 'deleted', 'expired');
      if not found then
        raise exception 'job_not_eligible';
      end if;
    else
      insert into public.user_perks (user_id, no_ads)
      values (p_user_id, true)
      on conflict (user_id) do update set no_ads = true, updated_at = pg_catalog.now();
    end if;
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

revoke all on function public.claim_iap_product(
  uuid, text, text, text, text, int, int, boolean, uuid
) from public, anon, authenticated;
grant execute on function public.claim_iap_product(
  uuid, text, text, text, text, int, int, boolean, uuid
) to service_role;

-- The single-credit RPC counts the same sandbox ledger; allow the same limit so
-- App Review can buy every product once.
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
      if v_sandbox_count > 15 then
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
  where oid = 'public.claim_iap_product(uuid,text,text,text,text,int4,int4,bool,uuid)'::pg_catalog.regprocedure;
  if pg_catalog.pg_has_role('authenticated', v_owner, 'MEMBER')
     or pg_catalog.pg_has_role('anon', v_owner, 'MEMBER') then
    raise exception 'claim_iap_product owner must not be assumable by API roles';
  end if;
end;
$$;

notify pgrst, 'reload schema';
commit;
