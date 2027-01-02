-- Adds map coordinates to web form submissions and uses them when approving.
-- Run AFTER job_submissions_NOT_APPLIED.sql, once, in Supabase SQL Editor.

alter table public.job_submissions
  add column if not exists latitude double precision check (latitude is null or latitude between 38 and 42),
  add column if not exists longitude double precision check (longitude is null or longitude between 44 and 51);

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

  if s.latitude is not null and s.longitude is not null then
    lat := s.latitude; lng := s.longitude;
  else
    select x.la, x.ln into lat, lng from (values
      ('binaqadi',40.4700,49.8350),('qaradag',40.3000,49.7330),('narimanov',40.4001,49.8523),('nesimi',40.3950,49.8340),
      ('nizami',40.3712,49.8372),('sabunchu',40.4420,49.9480),('suraxani',40.4310,49.9750),('xetai',40.3770,49.8750),
      ('yasamal',40.3950,49.8080),('28-may',40.3798,49.8472),('genclik',40.4001,49.8523),('koroglu',40.4150,49.8600),
      ('icherisheher',40.3661,49.8322),('elmler',40.3745,49.8135)
    ) as x(sl, la, ln) where x.sl = d.slug;
    if lat is null then lat := 40.4093; lng := 49.8671; end if;
  end if;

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
