-- ETOILE — 0017: تشغيل محرك التنبيهات كل ربع ساعة بدون تدخل.

create or replace function app.eval_alerts_all()
returns int language plpgsql security definer set search_path = public, pg_temp as $$
declare r record; n int := 0;
begin
  for r in select id from seasons where status = 'active' loop
    begin
      n := n + app.eval_alerts(r.id);
    exception when others then
      -- a season with bad data must not stop the others
      null;
    end;
  end loop;
  return n;
end $$;

revoke all on function app.eval_alerts_all() from public;
grant execute on function app.eval_alerts_all() to postgres, service_role;

do $$
begin
  create extension if not exists pg_cron;
exception when others then
  raise notice 'pg_cron is not available on this plan';
end $$;

do $$
begin
  perform cron.unschedule('etoile-eval-alerts')
   where exists (select 1 from cron.job where jobname = 'etoile-eval-alerts');
exception when others then null;
end $$;

do $$
begin
  perform cron.schedule('etoile-eval-alerts', '*/15 * * * *', 'select app.eval_alerts_all()');
exception when others then
  raise notice 'could not schedule the alert job: %', sqlerrm;
end $$;
