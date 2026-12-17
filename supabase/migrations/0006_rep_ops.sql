-- ETOILE — 0006: rep-facing operations (assign destinations, my day, skip destination).

create or replace function app.assign_destinations(p_trip uuid, p_destination_ids uuid[], p_override_limit boolean default false)
returns int
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_trip trips; v_rep reps; v_n int := 0; v_id uuid; v_seq int := 0; v_limit int;
begin
  if not app.has_perm('trips.manage') then raise exception 'not allowed' using errcode = '42501'; end if;
  select * into v_trip from trips where id = p_trip;
  if not found then raise exception 'trip not found' using errcode = '22023'; end if;
  select * into v_rep from reps where id = v_trip.rep_id;
  v_limit := v_rep.max_destinations;
  if array_length(p_destination_ids, 1) > v_limit and not (p_override_limit and app.is_super()) then
    raise exception 'destination count % exceeds the limit % for this rep', array_length(p_destination_ids, 1), v_limit
      using errcode = '22023';
  end if;
  perform set_config('app.audit_reason', 'assign destinations', true);
  delete from trip_destinations where trip_id = p_trip;
  foreach v_id in array p_destination_ids loop
    v_seq := v_seq + 1;
    insert into trip_destinations (trip_id, destination_id, seq) values (p_trip, v_id, v_seq);
    v_n := v_n + 1;
  end loop;
  return v_n;
end $$;

create or replace function app.skip_destination(p_trip_destination uuid, p_reason text)
returns trip_destinations
language plpgsql security definer set search_path = public, pg_temp as $$
declare v trip_destinations; v_trip trips;
begin
  select * into v from trip_destinations where id = p_trip_destination;
  if not found then raise exception 'destination row not found' using errcode = '22023'; end if;
  select * into v_trip from trips where id = v.trip_id;
  if not (app.has_perm('trips.manage') or v_trip.rep_id = app.rep_id()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  if coalesce(trim(p_reason), '') = '' then raise exception 'reason required' using errcode = '22023'; end if;
  perform set_config('app.audit_reason', 'skip destination: ' || p_reason, true);
  update trip_destinations set status = 'skipped' where id = p_trip_destination returning * into v;
  return v;
end $$;

-- one round trip for the rep home screen
create or replace function app.my_day()
returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_rep reps; v_trip trips; v_sched daily_schedules; v_visit warehouse_visits; v jsonb;
begin
  select * into v_rep from reps where user_id = app.uid() and status = 'active';
  if not found then return jsonb_build_object('rep', null); end if;
  select * into v_sched from daily_schedules where rep_id = v_rep.id and work_date = current_date;
  select * into v_visit from warehouse_visits where rep_id = v_rep.id and work_date = current_date;
  select * into v_trip from trips where rep_id = v_rep.id and status in ('open','departed','returned')
   order by created_at desc limit 1;

  select jsonb_build_object(
    'rep', jsonb_build_object('id', v_rep.id, 'code', v_rep.code, 'full_name', v_rep.full_name,
                              'max_destinations', v_rep.max_destinations, 'warehouse_id', v_rep.warehouse_id),
    'season', (select jsonb_build_object('id', s.id, 'name', s.name) from seasons s where s.id = v_rep.season_id),
    'warehouse', (select jsonb_build_object('id', w.id, 'name', w.name, 'lat', w.lat, 'lng', w.lng,
                                            'geofence_radius_m', w.geofence_radius_m,
                                            'departure_distance_m', w.departure_distance_m)
                    from warehouses w where w.id = v_rep.warehouse_id),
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

grant execute on function app.assign_destinations(uuid, uuid[], boolean) to authenticated;
grant execute on function app.skip_destination(uuid, text) to authenticated;
grant execute on function app.my_day() to authenticated;
