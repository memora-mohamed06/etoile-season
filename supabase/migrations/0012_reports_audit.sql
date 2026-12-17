-- ETOILE — 0012: التقارير وسجل التدقيق.

create or replace function app.report_range(p_season uuid, p_from date, p_to date)
returns jsonb language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(jsonb_agg(row_json order by work_date, full_name), '[]'::jsonb) from (
    select jsonb_build_object(
      'work_date', d.day, 'rep_id', r.id, 'full_name', r.full_name, 'code', r.code,
      'arrived_at', w.arrived_at, 'late_minutes', w.late_minutes,
      'scheduled_at', s.required_arrival_at,
      'destinations_planned', (select count(*) from trip_destinations td join trips t2 on t2.id = td.trip_id
                                where t2.rep_id = r.id and t2.work_date = d.day),
      'destinations_done', (select count(*) from trip_destinations td join trips t3 on t3.id = td.trip_id
                             where t3.rep_id = r.id and t3.work_date = d.day and td.status = 'arrived'),
      'returns_count', (select count(*) from returns rt where rt.rep_id = r.id and rt.recorded_at::date = d.day),
      'returns_qty', (select coalesce(sum(rt.quantity),0) from returns rt where rt.rep_id = r.id and rt.recorded_at::date = d.day),
      'due_total', (select coalesce(sum(de.total),0) from due_entries de where de.rep_id = r.id and de.work_date = d.day)
    ) as row_json, d.day as work_date, r.full_name
    from (select gs::date as day from generate_series(p_from, p_to, interval '1 day') gs) d
    cross join reps r
    left join warehouse_visits w on w.rep_id = r.id and w.work_date = d.day
    left join daily_schedules s on s.rep_id = r.id and s.work_date = d.day
    where r.season_id = p_season and r.status <> 'archived'
      and (app.has_perm('reports.view') or r.id = app.rep_id())
      and (w.id is not null or s.id is not null
           or exists (select 1 from trips t4 where t4.rep_id = r.id and t4.work_date = d.day))
  ) x $$;

create or replace function app.audit_page(p_limit int default 100, p_action text default null)
returns jsonb language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', a.id, 'action', a.action, 'table_name', a.table_name, 'record_id', a.record_id,
    'actor_id', a.actor_user_id, 'actor_name', u.display_name, 'actor_role', a.actor_role,
    'reason', a.reason, 'occurred_at', a.occurred_at, 'hash', a.hash
  ) order by a.occurred_at desc), '[]'::jsonb)
  from (
    select * from audit_log
     where app.has_perm('audit.view')
       and (p_action is null or action = p_action)
     order by occurred_at desc limit greatest(1, least(coalesce(p_limit,100), 500))
  ) a
  left join users u on u.id = a.actor_user_id $$;

create or replace function public.report_range(p_season uuid, p_from date, p_to date)
returns jsonb language sql as $$ select app.report_range(p_season, p_from, p_to) $$;

create or replace function public.audit_page(p_limit int default 100, p_action text default null)
returns jsonb language sql as $$ select app.audit_page(p_limit, p_action) $$;

grant execute on function public.report_range(uuid,date,date) to authenticated;
grant execute on function public.audit_page(int,text) to authenticated;
