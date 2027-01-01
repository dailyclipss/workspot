-- Web form (workspot.az/elan-ver) submissions.
-- Run ONCE in Supabase SQL Editor. Anonymous visitors can only INSERT into
-- job_submissions (no read/update/delete). Jobs only reach the public `jobs` table
-- when YOU run approve_job_submission(...) below.

create table if not exists public.job_submissions (
  id           uuid primary key default gen_random_uuid(),
  created_at   timestamptz not null default now(),
  status       text not null default 'new' check (status in ('new', 'approved', 'rejected')),
  business_name text not null check (char_length(business_name) between 2 and 120),
  title        text not null check (char_length(title) between 2 and 120),
  category_id  smallint not null references public.job_categories (id),
  district_id  smallint not null references public.districts (id),
  address      text check (address is null or char_length(address) <= 200),
  description  text check (description is null or char_length(description) <= 2000),
  contact_name text check (contact_name is null or char_length(contact_name) <= 80),
  phone        text not null check (phone ~ '^[0-9+() -]{7,20}$'),
  salary_min   integer check (salary_min is null or salary_min between 1 and 99999),
  salary_max   integer check (salary_max is null or salary_max between 1 and 99999),
  promoted_job_id uuid
);

alter table public.job_submissions enable row level security;
revoke all on public.job_submissions from anon, authenticated;
grant insert on public.job_submissions to anon;

drop policy if exists "Anon can submit" on public.job_submissions;
create policy "Anon can submit" on public.job_submissions
  for insert to anon
  with check (status = 'new' and promoted_job_id is null);

-- Approve: copies a submission into `jobs` as an approved, visible listing.
-- p_owner = your own auth.users id (Authentication -> Users). Callable only from the SQL editor / service role.
create or replace function public.approve_job_submission(p_id uuid, p_owner uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  s public.job_submissions%rowtype;
  d public.districts%rowtype;
  c public.job_categories%rowtype;
  new_id uuid;
  lat double precision;
  lng double precision;
  sal text;
begin
  select * into s from public.job_submissions where id = p_id and status = 'new' for update;
  if not found then raise exception 'submission not found or already handled'; end if;
  select * into d from public.districts where id = s.district_id;
  select * into c from public.job_categories where id = s.category_id;

  -- approximate district centres (same points the app uses)
  select x.la, x.ln into lat, lng from (values
    ('binaqadi',40.4700,49.8350),('qaradag',40.3000,49.7330),('narimanov',40.4001,49.8523),('nesimi',40.3950,49.8340),
    ('nizami',40.3712,49.8372),('sabunchu',40.4420,49.9480),('suraxani',40.4310,49.9750),('xetai',40.3770,49.8750),
    ('yasamal',40.3950,49.8080),('28-may',40.3798,49.8472),('genclik',40.4001,49.8523),('koroglu',40.4150,49.8600),
    ('icherisheher',40.3661,49.8322),('elmler',40.3745,49.8135)
  ) as x(sl, la, ln) where x.sl = d.slug;
  if lat is null then lat := 40.4093; lng := 49.8671; end if;

  sal := case
    when s.salary_min is not null and s.salary_max is not null and s.salary_min <> s.salary_max
      then least(s.salary_min, s.salary_max) || '-' || greatest(s.salary_min, s.salary_max)
    when coalesce(s.salary_min, s.salary_max) is not null then coalesce(s.salary_min, s.salary_max)::text
    else 'Razılaşma ilə' end;

  insert into public.jobs (
    business_name, title, category, category_id, district, district_id, description,
    salary, salary_min, salary_max, salary_amount, salary_type,
    phone_whatsapp, contact_person, address, address_text, latitude, longitude,
    has_vacancy, is_vip, user_id, ad_status, status, is_active, created_at
  ) values (
    s.business_name, s.title, c.name_az, s.category_id, d.name_az, s.district_id, coalesce(s.description, ''),
    sal, s.salary_min, s.salary_max, coalesce(s.salary_min, s.salary_max),
    case when s.salary_min is null and s.salary_max is null then 'negotiable' end,
    s.phone, s.contact_name, coalesce(s.address, ''), coalesce(s.address, ''), lat, lng,
    true, false, p_owner, 'approved', 'approved', true, now()
  ) returning id into new_id;

  update public.job_submissions set status = 'approved', promoted_job_id = new_id where id = p_id;
  return new_id;
end;
$$;
revoke all on function public.approve_job_submission(uuid, uuid) from public, anon, authenticated;

-- USAGE
--   select id, created_at, business_name, title, phone from public.job_submissions where status = 'new' order by created_at;
--   select public.approve_job_submission('<submission id>', '<your user id>');
--   update public.job_submissions set status = 'rejected' where id = '<submission id>';
-- ROLLBACK
--   drop function public.approve_job_submission(uuid, uuid); drop table public.job_submissions;
