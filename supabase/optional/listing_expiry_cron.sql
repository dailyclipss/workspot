-- Optional: run separately after the listing entitlements migration.
-- Schedule in the current database only when pg_cron is already installed.
do $$
declare
  v_exists boolean;
begin
  if not exists (select 1 from pg_catalog.pg_extension where extname = 'pg_cron') then
    raise notice 'pg_cron is not installed; listing expiry was not scheduled';
    return;
  end if;

  execute 'select exists (select 1 from cron.job where jobname = $1)'
    into v_exists using 'workspot-expire-listings';
  if not v_exists then
    execute 'select cron.schedule($1, $2, $3)'
      using 'workspot-expire-listings', '*/5 * * * *', 'select public.expire_listings()';
  end if;
end;
$$;
