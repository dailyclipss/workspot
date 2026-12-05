-- Lets a signed-in user remove their own listing. The jobs guard trigger stops
-- owners from changing ad_status, so removal is a real DELETE done here with a
-- strict ownership check instead of a direct table write from the app.
create or replace function public.owner_delete_listing(p_job_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_deleted int;
begin
  if v_uid is null then
    raise exception 'not_authenticated' using errcode = '28000';
  end if;

  delete from public.jobs
  where id = p_job_id
    and user_id = v_uid;
  get diagnostics v_deleted = row_count;

  if v_deleted = 0 then
    raise exception 'listing_not_found' using errcode = 'P0002';
  end if;
exception
  when foreign_key_violation then
    raise exception 'listing_in_use' using errcode = '23503';
end;
$$;

revoke all on function public.owner_delete_listing(uuid) from public, anon;
grant execute on function public.owner_delete_listing(uuid) to authenticated;
