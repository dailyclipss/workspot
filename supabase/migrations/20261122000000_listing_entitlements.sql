begin;

-- listing_kind is created here so the preflight can check every INSERT column.
alter table public.jobs
  add column if not exists listing_kind text,
  add column if not exists published_at timestamptz,
  add column if not exists expires_at timestamptz;

do $$
declare
  v_missing text;
begin
  select pg_catalog.string_agg(required.column_name, ', ' order by required.column_name)
  into v_missing
  from pg_catalog.unnest(array[
    'business_name', 'title', 'category', 'category_id', 'district', 'district_id',
    'description', 'salary_min', 'salary_max', 'salary_amount', 'salary', 'salary_type',
    'phone_whatsapp', 'contact_person', 'instagram', 'address',
    'latitude', 'longitude', 'has_vacancy', 'user_id',
    'ad_status', 'status', 'is_active', 'is_vip', 'listing_kind', 'id'
  ]) as required(column_name)
  where not exists (
    select 1
    from pg_catalog.pg_attribute a
    where a.attrelid = 'public.jobs'::pg_catalog.regclass
      and a.attname = required.column_name
      and a.attnum > 0 and not a.attisdropped
  );
  if v_missing is not null then
    raise exception 'create_listing: public.jobs missing required columns: %', v_missing;
  end if;
end;
$$;

create table if not exists public.listing_entitlements (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  source text not null check (source in ('apple_iap', 'epoint')),
  product_id text,
  apple_transaction_id text unique,
  apple_original_transaction_id text,
  environment text check (environment in ('Sandbox', 'Production')),
  status text not null default 'available' check (status in ('available', 'consumed', 'revoked')),
  job_id uuid,
  created_at timestamptz not null default now(),
  consumed_at timestamptz
);

create index if not exists listing_entitlements_available_user_idx
  on public.listing_entitlements (user_id, created_at, id) where status = 'available';

alter table public.listing_entitlements enable row level security;
revoke all on public.listing_entitlements from public, anon, authenticated;
grant select on public.listing_entitlements to authenticated;
grant all on public.listing_entitlements to service_role;
drop policy if exists listing_entitlements_select_own on public.listing_entitlements;
create policy listing_entitlements_select_own on public.listing_entitlements
  for select to authenticated using (user_id = auth.uid());

-- Usage survives job deletion, but is deleted with the account. A recreated
-- account is a new identity and can claim a free listing.
create table if not exists public.free_listing_usage (
  user_id uuid primary key references auth.users(id) on delete cascade,
  job_id uuid,
  used_at timestamptz not null default now()
);

alter table public.free_listing_usage enable row level security;
revoke all on public.free_listing_usage from public, anon, authenticated;
grant all on public.free_listing_usage to service_role;

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.jobs'::regclass and conname = 'jobs_listing_kind_check'
  ) then
    alter table public.jobs add constraint jobs_listing_kind_check
      check (listing_kind in ('free', 'paid'));
  end if;
end;
$$;

-- Match auth.users rather than casting potentially malformed legacy text.
insert into public.free_listing_usage (user_id)
select distinct u.id
from public.jobs j
join auth.users u on u.id::text = nullif(to_jsonb(j)->>'user_id', '')
on conflict (user_id) do nothing;

create or replace function public.create_listing(p_payload pg_catalog.jsonb)
returns pg_catalog.jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id pg_catalog.uuid := auth.uid();
  v_kind pg_catalog.text;
  v_entitlement_id pg_catalog.uuid;
  v_job_id pg_catalog.uuid;
  v_payload pg_catalog.jsonb;
  v_job public.jobs;
begin
  if v_user_id is null then
    raise exception 'authentication_required' using errcode = '42501';
  end if;
  if coalesce((auth.jwt()->>'is_anonymous')::pg_catalog.bool, false) then
    raise exception 'anonymous_not_allowed' using errcode = '42501';
  end if;
  if p_payload is null or pg_catalog.jsonb_typeof(p_payload) <> 'object' then
    raise exception 'invalid_listing_payload' using errcode = '22023';
  end if;

  insert into public.free_listing_usage (user_id)
  values (v_user_id)
  on conflict (user_id) do nothing;
  if found then
    v_kind := 'free';
  else
    select id into v_entitlement_id
    from public.listing_entitlements
    where user_id = v_user_id and status = 'available'
    order by created_at, id
    for update skip locked
    limit 1;
    if v_entitlement_id is null then
      raise exception 'payment_required' using errcode = 'P0001';
    end if;
    v_kind := 'paid';
  end if;

  select coalesce(pg_catalog.jsonb_object_agg(key, value), '{}'::pg_catalog.jsonb) into v_payload
  from pg_catalog.jsonb_each(p_payload)
  where key = any (array[
    'business_name', 'title', 'category', 'category_id', 'district', 'district_id',
    'description', 'salary_min', 'salary_max', 'salary_amount', 'salary', 'salary_type',
    'phone_whatsapp', 'contact_person', 'instagram', 'address',
    'latitude', 'longitude', 'has_vacancy'
  ]);
  v_job := pg_catalog.jsonb_populate_record(null::public.jobs, v_payload);

  insert into public.jobs (
    business_name, title, category, category_id, district, district_id,
    description, salary_min, salary_max, salary_amount, salary, salary_type,
    phone_whatsapp, contact_person, instagram, address,
    latitude, longitude, has_vacancy, user_id,
    ad_status, status, is_active, is_vip, listing_kind
  ) values (
    v_job.business_name, v_job.title, v_job.category, v_job.category_id,
    v_job.district, v_job.district_id, v_job.description, v_job.salary_min,
    v_job.salary_max, v_job.salary_amount, v_job.salary, v_job.salary_type,
    v_job.phone_whatsapp, v_job.contact_person, v_job.instagram, v_job.address,
    v_job.latitude, v_job.longitude, coalesce(v_job.has_vacancy, true),
    v_user_id, 'pending', 'pending', false, false, v_kind
  ) returning id into v_job_id;

  if v_kind = 'free' then
    update public.free_listing_usage set job_id = v_job_id where user_id = v_user_id;
  else
    update public.listing_entitlements
    set status = 'consumed', job_id = v_job_id, consumed_at = pg_catalog.now()
    where id = v_entitlement_id;
  end if;

  return pg_catalog.jsonb_build_object('id', v_job_id, 'listing_kind', v_kind);
end;
$$;

revoke all on function public.create_listing(jsonb) from public, anon, authenticated, service_role;
grant execute on function public.create_listing(jsonb) to authenticated;

-- The trigger recognizes the SECURITY DEFINER owner, not a client-set GUC.
do $$
declare
  v_owner name;
begin
  select pg_get_userbyid(proowner) into v_owner
  from pg_proc where oid = 'public.create_listing(jsonb)'::regprocedure;
  if pg_has_role('authenticated', v_owner, 'MEMBER')
     or pg_has_role('anon', v_owner, 'MEMBER') then
    raise exception 'create_listing owner must not be assumable by API roles';
  end if;
end;
$$;

create or replace function public.jobs_guard_privileged_columns()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if auth.uid() is null or public.is_admin() then
    return new;
  end if;

  if tg_op = 'INSERT' then
    new.ad_status := case when new.ad_status = 'pending_payment' then 'pending_payment' else 'pending' end;
    new.status := 'pending';
    new.is_active := false;
    new.is_vip := false;
    new.vip_until := null;
    new.vip_expires_at := null;
    new.is_verified := false;
    new.user_id := auth.uid();
    if current_user <> (
      select pg_catalog.pg_get_userbyid(p.proowner)
      from pg_catalog.pg_proc p
      where p.oid = 'public.create_listing(jsonb)'::pg_catalog.regprocedure
    ) then
      new.listing_kind := null;
    end if;
    new.published_at := null;
    new.expires_at := null;
  else
    new.ad_status := old.ad_status;
    new.status := old.status;
    new.is_active := old.is_active;
    new.is_vip := old.is_vip;
    new.vip_until := old.vip_until;
    new.vip_expires_at := old.vip_expires_at;
    new.is_verified := old.is_verified;
    new.listing_kind := old.listing_kind;
    new.published_at := old.published_at;
    new.expires_at := old.expires_at;
  end if;
  return new;
end;
$$;

create or replace function public.set_job_status_admin(p_job_id uuid, p_status text)
returns void
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if not public.is_admin() then
    raise exception 'admin role required' using errcode = '42501';
  end if;
  if p_status is null or p_status not in
     ('active', 'approved', 'pending', 'pending_payment', 'rejected', 'deleted') then
    raise exception 'invalid status' using errcode = '22023';
  end if;

  update public.jobs
     set ad_status = p_status,
         status = p_status,
         is_active = (p_status in ('active', 'approved')),
         published_at = case when p_status in ('active', 'approved')
           then coalesce(published_at, now()) else published_at end,
         expires_at = case
           when p_status in ('active', 'approved') and listing_kind = 'free'
             then coalesce(expires_at, coalesce(published_at, now()) + interval '14 days')
           when p_status in ('active', 'approved') and listing_kind = 'paid'
             then coalesce(expires_at, coalesce(published_at, now()) + interval '29 days')
           else expires_at end
   where id = p_job_id;
  if not found then
    raise exception 'job not found or not updatable' using errcode = 'P0002';
  end if;
end;
$$;

create or replace function public.activate_job_admin(p_job_id uuid)
returns void
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if not public.is_admin() then
    raise exception 'admin role required' using errcode = '42501';
  end if;

  update public.jobs
     set ad_status = 'active', status = 'active', is_active = true,
         published_at = coalesce(published_at, now()),
         expires_at = case
           when listing_kind = 'free'
             then coalesce(expires_at, coalesce(published_at, now()) + interval '14 days')
           when listing_kind = 'paid'
             then coalesce(expires_at, coalesce(published_at, now()) + interval '29 days')
           else expires_at end
   where id = p_job_id;

  if not found then
    raise exception 'job not found or not updatable' using errcode = 'P0002';
  end if;
end;
$$;

create or replace function public.expire_listings()
returns void
language sql
security definer
set search_path = public
as $$
  update public.jobs
  set ad_status = case when ad_status in ('rejected', 'deleted')
        then ad_status else 'expired' end,
      is_active = false
  where expires_at < now()
    and (ad_status not in ('expired', 'rejected', 'deleted')
         or ad_status is null or is_active is distinct from false);
$$;

revoke all on function public.expire_listings() from public, anon, authenticated;
grant execute on function public.expire_listings() to service_role;

notify pgrst, 'reload schema';
commit;
