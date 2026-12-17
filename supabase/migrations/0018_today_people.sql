-- ETOILE — 0018: مين مين النهاردة (لتفاصيل بطاقات لوحة اليوم).

create or replace function app.today_people(p_season uuid)
returns jsonb language sql stable security definer set search_path = public, pg_temp as $$
  select case when not (app.has_perm('trips.view') or app.is_super()) then '[]'::jsonb else
  coalesce(jsonb_agg(jsonb_build_object(
    'rep_id', r.id, 'full_name', r.full_name, 'code', r.code,
    'work_state', coalesce(t.work_state::text, 'not_started'),
    'arrived_at', w.arrived_at, 'late_minutes', w.late_minutes,
    'scheduled_at', s.required_arrival_at,
    'destinations_done', (select count(*) from trip_destinations td join trips t2 on t2.id = td.trip_id
                           where t2.rep_id = r.id and t2.work_date = current_date and td.status = 'arrived'),
    'destinations_total', (select count(*) from trip_destinations td join trips t3 on t3.id = td.trip_id
                            where t3.rep_id = r.id and t3.work_date = current_date)
  ) order by r.code), '[]'::jsonb) end
  from reps r
  left join warehouse_visits w on w.rep_id = r.id and w.work_date = current_date
  left join daily_schedules s on s.rep_id = r.id and s.work_date = current_date
  left join trips t on t.rep_id = r.id and t.work_date = current_date
  where r.season_id = p_season and r.status = 'active' $$;

create or replace function public.today_people(p_season uuid) returns jsonb language sql as $$ select app.today_people(p_season) $$;
grant execute on function public.today_people(uuid) to authenticated;
