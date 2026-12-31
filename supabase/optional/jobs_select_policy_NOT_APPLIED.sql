-- NOT APPLIED. Run manually in the Supabase SQL editor after reviewing.
--
-- Problem: public.jobs has two SELECT policies with USING (true) for role "public"
-- ("Allow public read jobs", "Public jobs read access"). Anyone holding the public
-- publishable key can read EVERY row (pending, rejected, deleted) and every column
-- (phone_whatsapp, contact_person, instagram, user_id).
--
-- This step fixes the ROW exposure only; columns are unchanged so every released
-- app version keeps working. Phone/contact gating is a separate, later step
-- that needs an app release.
--
-- Visible to everyone : active / approved listings (same rule the map uses)
-- Visible to the owner: their own listings, any status (my listings, payment flow)
-- Visible to admins   : everything (is_admin())

begin;

drop policy if exists "Allow public read jobs" on public.jobs;
drop policy if exists "Public jobs read access" on public.jobs;
drop policy if exists "Read visible, own or admin jobs" on public.jobs;
drop policy if exists "Anon reads visible jobs" on public.jobs;
drop policy if exists "Auth reads visible, own or admin jobs" on public.jobs;

create policy "Anon reads visible jobs" on public.jobs
  for select to anon
  using (
    coalesce(is_active, false) = true
    or lower(coalesce(ad_status, '')) in ('active', 'approved')
    or lower(coalesce(status, '')) in ('active', 'approved')
  );

-- Separate policy for signed-in users: anon has no EXECUTE on is_admin(), so a single
-- shared policy that calls it fails for guests ("permission denied for function is_admin").
create policy "Auth reads visible, own or admin jobs" on public.jobs
  for select to authenticated
  using (
    coalesce(is_active, false) = true
    or lower(coalesce(ad_status, '')) in ('active', 'approved')
    or lower(coalesce(status, '')) in ('active', 'approved')
    or auth.uid() = user_id
    or public.is_admin()
  );

commit;

-- Verify (run as anon, e.g. from the REST API with only the publishable key):
--   jobs?select=id&ad_status=in.(pending,rejected,pending_payment,deleted)&limit=1   -> []
--   jobs?select=id&ad_status=in.(active,approved)&limit=1                            -> a row
--
-- Rollback:
--   begin;
--   drop policy "Anon reads visible jobs" on public.jobs;
--   drop policy "Auth reads visible, own or admin jobs" on public.jobs;
--   create policy "Allow public read jobs" on public.jobs for select to public using (true);
--   create policy "Public jobs read access" on public.jobs for select to public using (true);
--   commit;
