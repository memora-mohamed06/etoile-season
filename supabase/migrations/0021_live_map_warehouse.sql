-- ETOILE — 0021: خريطة المدير الحية ومركز مراقبة المخازن.
-- كل الأرقام محسوبة من الجداول الحقيقية (warehouse_visits, trips, trip_events, gps_points, vehicles).
-- مفيش أي بيانات تجريبية ومفيش أي قيمة ثابتة.

-- ------------------------------------------------------------------ مساعدات
create or replace function app.haversine_m(lat1 double precision, lng1 double precision,
                                           lat2 double precision, lng2 double precision)
returns double precision language sql immutable as $$
  select 2 * 6371000 * asin(sqrt(
    power(sin(radians(lat2 - lat1) / 2), 2) +
    cos(radians(lat1)) * cos(radians(lat2)) * power(sin(radians(lng2 - lng1) / 2), 2)))
$$;

create or replace function app.setting_int(p_season uuid, p_key text, p_default int)
returns int language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(
    (select (value #>> '{}')::int from settings
      where key = p_key and (season_id = p_season or season_id is null)
      order by (season_id is not null) desc limit 1), p_default)
$$;

-- ------------------------------------------------------------------ الخريطة
create or replace function app.live_map(p_season uuid)
returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v jsonb; v_wh uuid; v_date date := current_date;
begin
  if not (app.has_perm('trips.view') or app.has_perm('gps.view') or app.is_super()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  v_wh := case when app.current_role() = 'warehouse_supervisor' then app.warehouse_id() else null end;

  select jsonb_build_object(
    'season', (select jsonb_build_object('id', s.id, 'name', s.name, 'status', s.status) from seasons s where s.id = p_season),
    'date', v_date,
    'settings', jsonb_build_object(
      'point_interval_seconds', app.setting_int(p_season, 'gps.point_interval_seconds', 60),
      'min_accuracy_m', app.setting_int(p_season, 'gps.min_accuracy_m', 150)),
    'warehouses', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', w.id, 'name', w.name, 'code', w.code,
        'lat', w.lat, 'lng', w.lng, 'radius_m', w.geofence_radius_m) order by w.name)
      from warehouses w
      where w.season_id = p_season and w.is_active
        and (v_wh is null or w.id = v_wh)), '[]'::jsonb),
    'destinations', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', d.id, 'name', d.name, 'address', d.address,
        'lat', d.lat, 'lng', d.lng, 'radius_m', d.radius_m) order by d.name)
      from destinations d
      where d.season_id = p_season and d.is_active and d.lat is not null and d.lng is not null), '[]'::jsonb),
    'reps', coalesce((
      select jsonb_agg(jsonb_build_object(
        'rep_id', r.id, 'full_name', r.full_name, 'code', r.code,
        'warehouse_id', r.warehouse_id, 'phone', r.phone,
        'trip_id', t.id, 'work_state', coalesce(t.work_state::text, 'not_started'),
        'arrived_at', wv.arrived_at, 'late_minutes', wv.late_minutes,
        'scheduled_at', ds.required_arrival_at,
        'departed_at', t.departed_at, 'returned_at', t.returned_at,
        'plate_no', (select v.plate_no from vehicles v
                      where v.rep_id = r.id and v.is_active order by v.plate_no limit 1),
        'last_lat', g.lat, 'last_lng', g.lng, 'last_at', g.recorded_at,
        'last_accuracy_m', g.accuracy_m, 'battery_pct', g.battery_pct,
        'age_seconds', case when g.recorded_at is null then null
                            else extract(epoch from (now() - g.recorded_at))::int end,
        'points_today', (select count(*) from gps_points gp where gp.rep_id = r.id and gp.recorded_at >= v_date),
        'distance_m_today', (
          select coalesce(sum(app.haversine_m(p.lat, p.lng, p.prev_lat, p.prev_lng)), 0)::int
          from (select lat, lng, lag(lat) over (order by recorded_at) as prev_lat,
                       lag(lng) over (order by recorded_at) as prev_lng
                from gps_points where rep_id = r.id and recorded_at >= v_date) p
          where p.prev_lat is not null),
        'destinations_done', (select count(*) from trip_destinations td
                               where td.trip_id = t.id and td.status = 'arrived'),
        'destinations_total', (select count(*) from trip_destinations td where td.trip_id = t.id),
        'next_destination', (
          select jsonb_build_object('name', d.name, 'lat', d.lat, 'lng', d.lng,
                                    'seq', td.seq, 'status', td.status::text)
          from trip_destinations td join destinations d on d.id = td.destination_id
          where td.trip_id = t.id and td.status = 'planned'
          order by td.seq limit 1)
      ) order by r.code)
      from reps r
      left join trips t on t.rep_id = r.id and t.work_date = v_date and t.status <> 'cancelled'
      left join warehouse_visits wv on wv.rep_id = r.id and wv.work_date = v_date
      left join daily_schedules ds on ds.rep_id = r.id and ds.work_date = v_date
      left join lateral (
        select gp.lat, gp.lng, gp.recorded_at, gp.accuracy_m, gp.battery_pct
        from gps_points gp
        where gp.rep_id = r.id and gp.recorded_at >= v_date
        order by gp.recorded_at desc limit 1) g on true
      where r.season_id = p_season and r.status = 'active'
        and (v_wh is null or r.warehouse_id = v_wh)), '[]'::jsonb)
  ) into v;
  return v;
end $$;

create or replace function public.live_map(p_season uuid) returns jsonb
language sql as $$ select app.live_map(p_season) $$;
grant execute on function public.live_map(uuid) to authenticated;

-- خط سير رحلة واحدة من النقاط المسجلة فعليًا.
create or replace function app.rep_route(p_trip uuid)
returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_trip trips; v_out jsonb;
begin
  select * into v_trip from trips where id = p_trip;
  if v_trip.id is null then raise exception 'trip not found' using errcode = 'P0002'; end if;
  if not (app.has_perm('trips.view') or app.is_super() or v_trip.rep_id = app.rep_id()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'trip_id', v_trip.id,
    'rep_id', v_trip.rep_id,
    'work_date', v_trip.work_date,
    'points', coalesce((
      select jsonb_agg(jsonb_build_object('t', gp.recorded_at, 'lat', gp.lat, 'lng', gp.lng,
                                          'acc', gp.accuracy_m, 'speed', gp.speed_mps) order by gp.recorded_at)
      from gps_points gp where gp.trip_id = v_trip.id), '[]'::jsonb),
    'events', coalesce((
      select jsonb_agg(jsonb_build_object('stage', te.stage::text, 't', te.occurred_at,
                                          'lat', te.lat, 'lng', te.lng) order by te.occurred_at)
      from trip_events te where te.trip_id = v_trip.id), '[]'::jsonb)
  ) into v_out;
  return v_out;
end $$;

create or replace function public.rep_route(p_trip uuid) returns jsonb
language sql as $$ select app.rep_route(p_trip) $$;
grant execute on function public.rep_route(uuid) to authenticated;

-- ------------------------------------------------------- مركز مراقبة المخازن
create or replace function app.warehouse_control(p_season uuid, p_date date default current_date)
returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v jsonb; v_wh uuid; v_wait_alert int; v_load_alert int;
begin
  if not (app.has_perm('trips.view') or app.is_super()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  v_wh := case when app.current_role() = 'warehouse_supervisor' then app.warehouse_id() else null end;
  v_wait_alert := app.setting_int(p_season, 'warehouse.wait_alert_minutes', 30);
  v_load_alert := app.setting_int(p_season, 'warehouse.load_alert_minutes', 45);

  with base as (
    select w.id as warehouse_id, w.name, w.code,
           r.id as rep_id, r.full_name, r.code as rep_code,
           (select v.plate_no from vehicles v where v.rep_id = r.id and v.is_active order by v.plate_no limit 1) as plate_no,
           wv.arrived_at, wv.late_minutes, wv.geo_verified,
           t.id as trip_id, t.work_state,
           (select min(te.occurred_at) from trip_events te where te.trip_id = t.id and te.stage = 'vehicle_in') as vehicle_in_at,
           (select min(te.occurred_at) from trip_events te where te.trip_id = t.id and te.stage = 'load_start') as load_start_at,
           (select min(te.occurred_at) from trip_events te where te.trip_id = t.id and te.stage = 'load_end') as load_end_at,
           (select min(te.occurred_at) from trip_events te where te.trip_id = t.id and te.stage = 'vehicle_lock') as locked_at,
           (select min(te.occurred_at) from trip_events te where te.trip_id = t.id and te.stage = 'departure') as departed_at,
           (select min(te.occurred_at) from trip_events te where te.trip_id = t.id and te.stage = 'return_to_warehouse') as returned_at,
           (select count(*) from trip_destinations td where td.trip_id = t.id and td.status = 'arrived') as dest_done,
           (select count(*) from trip_destinations td where td.trip_id = t.id) as dest_total
    from warehouses w
    join reps r on r.warehouse_id = w.id and r.season_id = p_season and r.status = 'active'
    left join warehouse_visits wv on wv.rep_id = r.id and wv.work_date = p_date
    left join trips t on t.rep_id = r.id and t.work_date = p_date and t.status <> 'cancelled'
    where w.season_id = p_season and w.is_active
      and (v_wh is null or w.id = v_wh)
  ), calc as (
    select base.*,
      case when arrived_at is not null and vehicle_in_at is not null
           then greatest(0, extract(epoch from (vehicle_in_at - arrived_at)) / 60)::int end as wait_minutes,
      case when vehicle_in_at is not null and load_end_at is not null
           then greatest(0, extract(epoch from (load_end_at - vehicle_in_at)) / 60)::int end as load_minutes,
      case when load_end_at is not null and departed_at is not null
           then greatest(0, extract(epoch from (departed_at - load_end_at)) / 60)::int end as lock_to_departure_minutes,
      case when arrived_at is not null and vehicle_in_at is null
           then greatest(0, extract(epoch from (now() - arrived_at)) / 60)::int end as waiting_now_minutes,
      case when vehicle_in_at is not null and load_end_at is null
           then greatest(0, extract(epoch from (now() - vehicle_in_at)) / 60)::int end as loading_now_minutes
    from base
  )
  select jsonb_build_object(
    'season_id', p_season,
    'date', p_date,
    'thresholds', jsonb_build_object('wait_alert_minutes', v_wait_alert, 'load_alert_minutes', v_load_alert),
    'warehouses', coalesce(jsonb_agg(w_obj order by w_name), '[]'::jsonb)
  ) into v
  from (
    select code as w_code, name as w_name,
      jsonb_build_object(
        'id', warehouse_id, 'name', name, 'code', code,
        'reps_total', count(*),
        'arrived', count(arrived_at),
        'not_arrived', count(*) filter (where arrived_at is null),
        'late', count(*) filter (where coalesce(late_minutes, 0) > 0),
        'waiting_now', count(*) filter (where arrived_at is not null and vehicle_in_at is null),
        'loading_now', count(*) filter (where vehicle_in_at is not null and load_end_at is null),
        'loaded', count(*) filter (where load_end_at is not null),
        'departed', count(departed_at),
        'on_road', count(*) filter (where work_state in ('departed','en_route','at_destination','all_destinations_done')),
        'returned', count(*) filter (where work_state in ('back_at_warehouse','day_closed')),
        'late_wait', count(*) filter (where coalesce(wait_minutes, waiting_now_minutes, 0) > v_wait_alert),
        'late_load', count(*) filter (where coalesce(load_minutes, loading_now_minutes, 0) > v_load_alert),
        'avg_wait_minutes', round(avg(wait_minutes) filter (where wait_minutes is not null))::int,
        'avg_load_minutes', round(avg(load_minutes) filter (where load_minutes is not null))::int,
        'max_wait_minutes', max(coalesce(wait_minutes, waiting_now_minutes)),
        'max_load_minutes', max(coalesce(load_minutes, loading_now_minutes)),
        'rows', coalesce(jsonb_agg(jsonb_build_object(
          'rep_id', rep_id, 'full_name', full_name, 'rep_code', rep_code, 'plate_no', plate_no,
          'arrived_at', arrived_at, 'late_minutes', late_minutes, 'geo_verified', geo_verified,
          'trip_id', trip_id, 'work_state', coalesce(work_state::text, 'not_started'),
          'vehicle_in_at', vehicle_in_at, 'load_start_at', load_start_at, 'load_end_at', load_end_at,
          'locked_at', locked_at, 'departed_at', departed_at, 'returned_at', returned_at,
          'wait_minutes', wait_minutes, 'load_minutes', load_minutes,
          'waiting_now_minutes', waiting_now_minutes, 'loading_now_minutes', loading_now_minutes,
          'wait_flag', case when coalesce(wait_minutes, waiting_now_minutes) > v_wait_alert then 'late'
                            when coalesce(wait_minutes, waiting_now_minutes) > v_wait_alert * 2 / 3 then 'warn'
                            else 'ok' end,
          'load_flag', case when coalesce(load_minutes, loading_now_minutes) > v_load_alert then 'late'
                            when coalesce(load_minutes, loading_now_minutes) > v_load_alert * 2 / 3 then 'warn'
                            else 'ok' end,
          'dest_done', dest_done, 'dest_total', dest_total
        ) order by rep_code) filter (where rep_id is not null), '[]'::jsonb)
      ) as w_obj
    from calc
    group by warehouse_id, name, code
  ) x;
  return v;
end $$;

create or replace function public.warehouse_control(p_season uuid, p_date date default current_date)
returns jsonb language sql as $$ select app.warehouse_control(p_season, p_date) $$;
grant execute on function public.warehouse_control(uuid, date) to authenticated;

-- عتبات التأخير في المخزن: قابلة للتعديل من الإعدادات (القيم الافتراضية هنا).
insert into settings (season_id, key, value)
values (null, 'warehouse.wait_alert_minutes', '30'::jsonb),
       (null, 'warehouse.load_alert_minutes', '45'::jsonb)
on conflict (season_id, key) do nothing;
