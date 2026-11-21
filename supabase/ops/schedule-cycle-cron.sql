-- ==============================================================================
-- OPS: schedule automatic cycle initialization (pg_cron). Run by hand, once, on HOSTED Supabase.
-- ==============================================================================
-- This is NOT a migration on purpose. A job inside the migrations would initialize the current cycle on every
-- local `supabase db reset`, and several SQL tests (03, 11, 14, 15 ...) require an UNINITIALIZED current cycle.
--
-- Run in the Supabase SQL editor (role postgres) AFTER the migrations are pushed:
--   1. Dashboard > Database > Extensions > enable "pg_cron" (or let the statement below create it).
--   2. Run this file.
--   3. Check:  select jobid, jobname, schedule, active from cron.job;
--   4. After the first tick (15 min):  select status, return_message, start_time
--              from cron.job_run_details order by start_time desc limit 5;
--   5. Once at go-live, by hand:  select public.ensure_current_cycle();
--
-- What the job does: every 15 minutes it calls ensure_current_cycle(). That function computes the month in
-- Asia/Kolkata (pg_cron itself runs on UTC; 1st 00:00 IST is 18:30 UTC the day before, so the new cycle exists
-- within 15 minutes of IST midnight). Once the cycle exists the call returns immediately without taking any
-- lock, so the frequent schedule costs nothing, and a missed or failed run heals on the next tick.
--
-- MONITORING (nobody is told when this fails; a failing run only retries silently):
--   * On the 1st of every month check cron.job_run_details (query above).
--   * Free Supabase projects PAUSE after a period of inactivity and cron does NOT run while paused. Check the
--     project plan before launch; a paused project means no new cycle and nobody can pay.
--
-- To stop / remove the job:  select cron.unschedule('ensure-current-cycle');
-- ==============================================================================

CREATE EXTENSION IF NOT EXISTS pg_cron WITH SCHEMA pg_catalog;

-- Same job name replaces the existing job, so this file is safe to run again.
SELECT cron.schedule(
  'ensure-current-cycle',
  '*/15 * * * *',
  $job$SELECT public.ensure_current_cycle()$job$
);

SELECT jobid, jobname, schedule, command, active FROM cron.job WHERE jobname = 'ensure-current-cycle';
