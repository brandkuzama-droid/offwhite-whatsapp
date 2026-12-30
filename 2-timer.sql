-- المؤقت: كل دقيقة، ولا يستدعي الخادم إلا إذا كانت هناك حملة موزعة تعمل
create extension if not exists pg_cron;
create extension if not exists pg_net;
select cron.schedule('offwhite-auto-send', '* * * * *', $$
  select net.http_post(
    url := 'https://jkmatcqcrxwnnyxwldey.supabase.co/functions/v1/ow-admin',
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-cron-key', (select key from offwhite.cron_key)),
    body := '{"action":"tick"}'::jsonb, timeout_milliseconds := 60000)
  where exists (select 1 from offwhite.campaigns where status = 'sending' and spread_hours is not null)
$$);
