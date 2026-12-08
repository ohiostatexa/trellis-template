-- Turn on the nightly Planning Center sync. Run once in the Supabase SQL editor, AFTER:
--   * the Edge Functions are deployed (pco-sync, pco-people), and
--   * PCO_APP_ID and PCO_SECRET are set under Edge Functions -> Secrets.
-- Replace YOUR-PROJECT-REF below with your project's reference id (Project Settings -> General).

create extension if not exists pg_cron;
create extension if not exists pg_net;

-- This project's address, so the job knows where to call.
select vault.create_secret('https://YOUR-PROJECT-REF.supabase.co', 'trellis_project_url', 'Trellis: this project''s address, for the nightly sync');
-- A random password the job sends and pco-sync checks. Nobody needs to know it.
select vault.create_secret(encode(extensions.gen_random_bytes(32), 'hex'), 'trellis_sync_token', 'Trellis: lets the nightly job start pco-sync');

-- Every night at 08:00 UTC (3 or 4 am in the Eastern time zone). Change the time with cron.alter_job.
select cron.schedule('trellis-pco-sync', '0 8 * * *', 'select public.run_pco_sync()');

-- Try it now without writing anything: the result shows up a few seconds later in
--   select * from public.sync_runs order by id desc limit 1;
select public.run_pco_sync(true);
