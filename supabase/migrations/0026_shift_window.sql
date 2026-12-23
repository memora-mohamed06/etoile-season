-- ٢٦: الوردية ٨ ساعات بتبدأ من تسجيل دخول المندوب المخزن فعليًا (مش من ميعاد الخطة).

create or replace function app.shift_window(p_rep uuid, p_date date)
returns jsonb language sql stable security definer set search_path = public, pg_temp as $$
  with v as (
    select wv.arrived_at, r.season_id
      from warehouse_visits wv join reps r on r.id = wv.rep_id
     where wv.rep_id = p_rep and wv.work_date = p_date
     order by wv.arrived_at limit 1
  )
  select case when not exists (select 1 from v) then null else
    jsonb_build_object(
      'started_at', (select arrived_at from v),
      'hours', app.shift_hours((select season_id from v)),
      'ends_at', (select arrived_at + (app.shift_hours(season_id) || ' hours')::interval from v))
  end $$;

create or replace function public.shift_window(p_rep uuid, p_date date)
returns jsonb language sql stable security definer set search_path = public, pg_temp as $$
  select app.shift_window(p_rep, p_date) $$;
grant execute on function public.shift_window(uuid, date) to authenticated;

-- my_day: يضيف الوردية (من الدخول الفعلي) وخطة اليوم
create or replace function app.my_day()
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_rep reps; v_trip trips; v_sched daily_schedules; v_visit warehouse_visits; v_plan day_plans; v jsonb;
begin
  select * into v_rep from reps where user_id = app.uid() and status = 'active';
  if not found then return jsonb_build_object('rep', null); end if;
  select * into v_sched from daily_schedules where rep_id = v_rep.id and work_date = current_date;
  select * into v_visit from warehouse_visits where rep_id = v_rep.id and work_date = current_date order by arrived_at limit 1;
  select * into v_plan from day_plans where rep_id = v_rep.id and work_date = current_date;
  select * into v_trip from trips where rep_id = v_rep.id and status in ('open','departed','returned')
   order by created_at desc limit 1;

  select jsonb_build_object(
    'rep', jsonb_build_object('id', v_rep.id, 'code', v_rep.code, 'full_name', v_rep.full_name,
                              'max_destinations', v_rep.max_destinations, 'warehouse_id', v_rep.warehouse_id),
    'season', (select jsonb_build_object('id', s.id, 'name', s.name) from seasons s where s.id = v_rep.season_id),
    'warehouse', (select jsonb_build_object('id', w.id, 'name', w.name, 'lat', w.lat, 'lng', w.lng,
                                            'geofence_radius_m', w.geofence_radius_m,
                                            'departure_distance_m', w.departure_distance_m)
                    from warehouses w where w.id = coalesce(v_plan.warehouse_id, v_rep.warehouse_id)),
    'shift', app.shift_window(v_rep.id, current_date),
    'plan', case when v_plan.id is null then null else
      jsonb_build_object('warehouse_id', v_plan.warehouse_id, 'vehicle_id', v_plan.vehicle_id,
                         'destinations', coalesce((select jsonb_agg(d.name order by x.ord)
                            from unnest(v_plan.destination_ids) with ordinality as x(dest_id, ord)
                            join destinations d on d.id = x.dest_id), '[]'::jsonb),
                         'note', v_plan.note) end,
    'schedule', case when v_sched.id is null then null else
      jsonb_build_object('required_arrival_at', v_sched.required_arrival_at,
                         'required_departure_at', v_sched.required_departure_at,
                         'grace_minutes', v_sched.grace_minutes, 'note', v_sched.note) end,
    'visit', case when v_visit.id is null then null else
      jsonb_build_object('arrived_at', v_visit.arrived_at, 'late_minutes', v_visit.late_minutes,
                         'geo_verified', v_visit.geo_verified) end,
    'trip', case when v_trip.id is null then null else
      jsonb_build_object('id', v_trip.id, 'status', v_trip.status, 'work_state', v_trip.work_state,
                         'departed_at', v_trip.departed_at, 'returned_at', v_trip.returned_at) end,
    'stages', coalesce((select jsonb_agg(jsonb_build_object('stage', te.stage, 'occurred_at', te.occurred_at)
                                          order by te.occurred_at)
                          from trip_events te where te.trip_id = v_trip.id), '[]'::jsonb),
    'destinations', coalesce((select jsonb_agg(jsonb_build_object(
                                  'id', td.id, 'seq', td.seq, 'status', td.status,
                                  'arrived_at', td.arrived_at, 'name', d.name, 'address', d.address,
                                  'lat', d.lat, 'lng', d.lng, 'radius_m', d.radius_m) order by td.seq)
                                from trip_destinations td join destinations d on d.id = td.destination_id
                               where td.trip_id = v_trip.id), '[]'::jsonb),
    'returns_count', (select count(*) from returns r where r.rep_id = v_rep.id and r.recorded_at::date = current_date)
  ) into v;
  return v;
end $$;
