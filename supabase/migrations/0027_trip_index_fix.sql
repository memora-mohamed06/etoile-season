-- ٢٧: قيد الرحلة المفتوحة يبقى «رحلة مفتوحة واحدة لكل مندوب في اليوم» بدل «واحدة للمندوب للأبد».
-- من غيره، رحلة قديمة مفتوحة بتمنع يوم جديد، أو بتتبهدل وتتعدّل بدل ما ت تتساب.

drop index if exists trips_one_open_per_rep;
create unique index if not exists trips_one_open_per_rep_day
  on trips (rep_id, work_date) where status in ('open','departed');

-- record_arrival: يدوّر على رحلة النهاردة بس (مش أي رحلة مفتوحة قديمة)
create or replace function app.record_arrival(
  p_warehouse_id uuid, p_lat double precision, p_lng double precision,
  p_accuracy double precision, p_device_time timestamptz, p_client_event_id uuid)
returns warehouse_visits
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_rep reps; v_wh warehouses; v_dist double precision; v_visit warehouse_visits;
  v_skew integer; v_late integer; v_sched daily_schedules; v_trip trips;
begin
  if app.uid() is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  select * into v_visit from warehouse_visits where client_event_id = p_client_event_id;
  if found then return v_visit; end if;

  select * into v_rep from reps where user_id = app.uid() and status = 'active';
  if not found then raise exception 'current user is not an active rep' using errcode = '42501'; end if;

  select * into v_wh from warehouses where id = p_warehouse_id and is_active;
  if not found then raise exception 'warehouse not found' using errcode = '22023'; end if;
  if v_wh.lat is null or v_wh.lng is null then raise exception 'warehouse has no coordinates' using errcode = '22023'; end if;
  if p_lat is null or p_lng is null then raise exception 'GPS coordinates required' using errcode = '22023'; end if;

  v_dist := app.distance_m(p_lat, p_lng, v_wh.lat, v_wh.lng);
  if v_dist > v_wh.geofence_radius_m then
    raise exception 'outside warehouse geofence: % m (limit % m)', round(v_dist), v_wh.geofence_radius_m using errcode = '22023';
  end if;
  if p_accuracy is not null and p_accuracy > 150 then
    raise exception 'GPS accuracy too low: % m', round(p_accuracy) using errcode = '22023';
  end if;

  v_skew := case when p_device_time is null then null else round(extract(epoch from (now() - p_device_time)))::int end;

  select * into v_sched from app.today_schedule(v_rep.id);
  if found then
    v_late := greatest(0, (round(extract(epoch from (now()::time - v_sched.required_arrival_at)) / 60)::int) - v_sched.grace_minutes);
  end if;

  insert into warehouse_visits (season_id, rep_id, warehouse_id, work_date, arrived_at,
                                lat, lng, accuracy_m, distance_m, geo_verified, late_minutes,
                                device_time, clock_skew_seconds, time_source, client_event_id)
  values (v_rep.season_id, v_rep.id, v_wh.id, current_date, now(),
          p_lat, p_lng, p_accuracy, v_dist, true, v_late, p_device_time, v_skew, 'server', p_client_event_id)
  returning * into v_visit;

  select * into v_trip from trips
   where rep_id = v_rep.id and work_date = current_date and status in ('open','departed');
  if not found then
    insert into trips (season_id, rep_id, warehouse_id, work_date, status, work_state, started_at)
    values (v_rep.season_id, v_rep.id, v_wh.id, current_date, 'open', 'arrived_warehouse', now())
    returning * into v_trip;

    -- لو فيه خطة توزيع، التريجر apply_day_plan بيكون ملأ الوجهات — منكررهاش
    if not exists (select 1 from day_plans where rep_id = v_rep.id and work_date = current_date) then
      insert into trip_destinations (trip_id, destination_id, seq)
      select v_trip.id, d.id, row_number() over (order by d.name)
        from destinations d
       where d.season_id = v_rep.season_id and d.is_active
       order by d.name
       limit greatest(v_rep.max_destinations, 0);
    end if;
  else
    update trips set work_state = 'arrived_warehouse', started_at = coalesce(started_at, now())
     where id = v_trip.id;
  end if;

  if v_late is not null and v_late > 0 then
    insert into alerts (season_id, rep_id, type, severity, title, payload)
    values (v_rep.season_id, v_rep.id, 'late_arrival', 'warning', 'تأخر عن ميعاد اليوم',
            jsonb_build_object('late_minutes', v_late, 'required_arrival_at', v_sched.required_arrival_at));
  end if;

  return v_visit;
end $$;
