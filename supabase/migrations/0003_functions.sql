-- ETOILE — 0003: business logic in the database. UI shows state, does not enforce it.

-- ---------------------------------------------------------------- audit (append-only + hash chain)
create or replace function app.audit_trigger() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_prev text; v_hash text; v_actor uuid := app.uid(); v_role app_role;
  v_rec text; v_old jsonb; v_new jsonb; v_ts timestamptz := now(); v_payload text;
begin
  perform pg_advisory_xact_lock(hashtext('etoile_audit'));
  select hash into v_prev from audit_log order by id desc limit 1;
  select role into v_role from users where id = v_actor;

  if tg_op = 'DELETE' then
    v_old := to_jsonb(old); v_rec := coalesce(to_jsonb(old) ->> 'id', '');
  elsif tg_op = 'UPDATE' then
    v_old := to_jsonb(old); v_new := to_jsonb(new); v_rec := coalesce(to_jsonb(new) ->> 'id', '');
  else
    v_new := to_jsonb(new); v_rec := coalesce(to_jsonb(new) ->> 'id', '');
  end if;

  v_payload := coalesce(v_prev, '') || '|' || coalesce(v_actor::text, '') || '|' || tg_op || '|' ||
               tg_table_name || '|' || coalesce(v_rec, '') || '|' || coalesce(v_old::text, '') || '|' ||
               coalesce(v_new::text, '') || '|' ||
               to_char(v_ts at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US');
  v_hash := encode(sha256(convert_to(v_payload, 'utf8')), 'hex');

  insert into audit_log (occurred_at, actor_user_id, actor_role, action, table_name, record_id,
                         old_data, new_data, reason, source, prev_hash, hash)
  values (v_ts, v_actor, v_role, lower(tg_op), tg_table_name, v_rec, v_old, v_new,
          nullif(current_setting('app.audit_reason', true), ''),
          nullif(current_setting('app.source', true), ''), v_prev, v_hash);
  return coalesce(new, old);
end $$;

create or replace function app.verify_audit_chain() returns table (broken_at bigint, total bigint)
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare r record; v_prev text := null; v_calc text; n bigint := 0;
begin
  for r in select * from audit_log order by id loop
    n := n + 1;
    v_calc := encode(sha256(convert_to(
        coalesce(v_prev, '') || '|' || coalesce(r.actor_user_id::text, '') || '|' || upper(r.action) || '|' ||
        r.table_name || '|' || coalesce(r.record_id, '') || '|' || coalesce(r.old_data::text, '') || '|' ||
        coalesce(r.new_data::text, '') || '|' ||
        to_char(r.occurred_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US'), 'utf8')), 'hex');
    if r.prev_hash is distinct from v_prev or v_calc <> r.hash then
      broken_at := r.id; total := n; return next;
    end if;
    v_prev := r.hash;
  end loop;
  broken_at := null; total := n; return next;
end $$;

-- attach audit to every mutable business table
do $$
declare t text;
begin
  foreach t in array array['seasons','shifts','warehouses','reps','daily_schedules','settings',
                           'return_reasons','destinations','trips','trip_destinations','warehouse_visits',
                           'trip_events','returns','evaluation_criteria','evaluations','due_entries',
                           'alert_rules','users','role_permissions','user_permission_overrides','vehicles']
  loop
    execute format('drop trigger if exists audit_%1$s on %1$s', t);
    execute format('create trigger audit_%1$s after insert or update or delete on %1$s
                    for each row execute function app.audit_trigger()', t);
  end loop;
end $$;

-- ---------------------------------------------------------------- geo
create or replace function app.distance_m(p_lat1 double precision, p_lng1 double precision,
                                          p_lat2 double precision, p_lng2 double precision)
returns double precision language sql immutable as $$
  select 2 * 6371000 * asin(sqrt(
      power(sin(radians(p_lat2 - p_lat1) / 2), 2) +
      cos(radians(p_lat1)) * cos(radians(p_lat2)) * power(sin(radians(p_lng2 - p_lng1) / 2), 2)))
$$;

-- ---------------------------------------------------------------- settings helper
create or replace function app.setting(p_key text, p_season uuid default null)
returns jsonb language sql stable as $$
  select coalesce(
    (select s.value from settings s where s.key = p_key and s.season_id = p_season),
    (select s.value from settings s where s.key = p_key and s.season_id is null))
$$;

-- ---------------------------------------------------------------- attendance
create or replace function app.today_schedule(p_rep uuid) returns daily_schedules
language sql stable as $$
  select * from daily_schedules where rep_id = p_rep and work_date = current_date
$$;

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
  if found then return v_visit; end if;                      -- idempotent replay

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

  v_skew := case when p_device_time is null then null
                 else round(extract(epoch from (now() - p_device_time)))::int end;

  select * into v_sched from app.today_schedule(v_rep.id);
  if found then
    v_late := greatest(0,
      (round(extract(epoch from (now()::time - v_sched.required_arrival_at)) / 60)::int) - v_sched.grace_minutes);
  end if;

  insert into warehouse_visits (season_id, rep_id, warehouse_id, work_date, arrived_at,
                                lat, lng, accuracy_m, distance_m, geo_verified, late_minutes,
                                device_time, clock_skew_seconds, time_source, client_event_id)
  values (v_rep.season_id, v_rep.id, v_wh.id, current_date, now(),
          p_lat, p_lng, p_accuracy, v_dist, true, v_late,
          p_device_time, v_skew, 'server', p_client_event_id)
  returning * into v_visit;

  select * into v_trip from trips where rep_id = v_rep.id and status in ('open','departed');
  if not found then
    insert into trips (season_id, rep_id, warehouse_id, work_date, status, work_state, started_at)
    values (v_rep.season_id, v_rep.id, v_wh.id, current_date, 'open', 'arrived_warehouse', now())
    returning * into v_trip;
  else
    update trips set work_state = 'arrived_warehouse',
                     started_at = coalesce(started_at, now())
     where id = v_trip.id;
  end if;

  if v_late is not null and v_late > 0 then
    insert into alerts (season_id, rep_id, type, severity, title, payload)
    values (v_rep.season_id, v_rep.id, 'late_arrival', 'warning', 'تأخر عن ميعاد اليوم',
            jsonb_build_object('late_minutes', v_late, 'required_arrival_at', v_sched.required_arrival_at));
  end if;

  return v_visit;
end $$;

-- ---------------------------------------------------------------- warehouse / loading stages
create or replace function app.record_stage(
  p_trip_id uuid, p_stage trip_stage, p_lat double precision default null, p_lng double precision default null,
  p_accuracy double precision default null, p_device_time timestamptz default null,
  p_client_event_id uuid default gen_random_uuid(), p_note text default null)
returns trip_events
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_trip trips; v_wh warehouses; v_rep reps; v_ev trip_events; v_dist double precision;
  v_prev trip_stage; v_skew integer; v_allowed trip_stage; v_is_admin boolean;
begin
  select * into v_ev from trip_events where client_event_id = p_client_event_id;
  if found then return v_ev; end if;

  select * into v_trip from trips where id = p_trip_id;
  if not found then raise exception 'trip not found' using errcode = '22023'; end if;
  select * into v_wh from warehouses where id = v_trip.warehouse_id;
  select * into v_rep from reps where id = v_trip.rep_id;

  v_is_admin := app.has_perm('trips.manage')
                or (app.current_role() = 'warehouse_supervisor' and app.warehouse_id() = v_trip.warehouse_id);
  if not v_is_admin and v_rep.user_id is distinct from app.uid() then
    raise exception 'not allowed for this trip' using errcode = '42501';
  end if;

  select stage into v_prev from trip_events where trip_id = p_trip_id
   order by occurred_at desc, stage desc limit 1;
  v_allowed := case
                 when v_prev is null then 'vehicle_in'::trip_stage
                 when v_prev = 'vehicle_in' then 'load_start'::trip_stage
                 when v_prev = 'load_start' then 'load_end'::trip_stage
                 when v_prev = 'load_end' then 'vehicle_lock'::trip_stage
                 when v_prev = 'vehicle_lock' then 'departure'::trip_stage
                 when v_prev = 'departure' then 'return_to_warehouse'::trip_stage
                 when v_prev = 'return_to_warehouse' then 'day_closed'::trip_stage
                 else null end;
  if (v_allowed is null or p_stage <> v_allowed) and not app.has_perm('trips.manage') then
    raise exception 'out of sequence: next allowed stage is % (got %)', coalesce(v_allowed::text, 'none'), p_stage
      using errcode = '22023';
  end if;

  if p_stage = 'day_closed' then
    if exists (select 1 from trip_destinations td
                where td.trip_id = p_trip_id and td.status = 'planned')
       and not app.has_perm('trips.manage') then
      raise exception 'cannot close the day before finishing all destinations' using errcode = '22023';
    end if;
  end if;

  if p_stage = 'departure' then
    if p_lat is null or p_lng is null then raise exception 'GPS required to register departure' using errcode = '22023'; end if;
    v_dist := app.distance_m(p_lat, p_lng, v_wh.lat, v_wh.lng);
    if v_dist < v_wh.departure_distance_m then
      raise exception 'departure needs at least % m from warehouse (now % m)', v_wh.departure_distance_m, round(v_dist)
        using errcode = '22023';
    end if;
  elsif p_lat is not null and v_wh.lat is not null then
    v_dist := app.distance_m(p_lat, p_lng, v_wh.lat, v_wh.lng);
  end if;

  v_skew := case when p_device_time is null then null
                 else round(extract(epoch from (now() - p_device_time)))::int end;

  insert into trip_events (trip_id, stage, occurred_at, device_time, clock_skew_seconds, time_source,
                           lat, lng, accuracy_m, distance_from_warehouse_m, recorded_by, note, client_event_id)
  values (p_trip_id, p_stage, clock_timestamp(), p_device_time, v_skew,
          (case when p_device_time is null then 'server' else 'device' end)::time_source,
          p_lat, p_lng, p_accuracy, v_dist, app.uid(), p_note, p_client_event_id)
  returning * into v_ev;

  update trips set
    work_state = (case p_stage
                   when 'vehicle_in' then 'vehicle_in'
                   when 'load_start' then 'loading'
                   when 'load_end' then 'load_done'
                   when 'vehicle_lock' then 'locked'
                   when 'departure' then 'departed'
                   when 'return_to_warehouse' then 'back_at_warehouse'
                   when 'day_closed' then 'day_closed' end)::work_state,
    status = case p_stage
               when 'departure' then 'departed'::trip_status
               when 'return_to_warehouse' then 'returned'::trip_status
               when 'day_closed' then 'closed'::trip_status
               else status end,
    departed_at = case when p_stage = 'departure' then now() else departed_at end,
    returned_at = case when p_stage = 'return_to_warehouse' then now() else returned_at end,
    closed_at = case when p_stage = 'day_closed' then now() else closed_at end
  where id = p_trip_id;

  return v_ev;
end $$;

-- ---------------------------------------------------------------- destination arrival
create or replace function app.record_destination_arrival(
  p_trip_destination_id uuid, p_lat double precision, p_lng double precision,
  p_accuracy double precision default null, p_device_time timestamptz default null)
returns trip_destinations
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_td trip_destinations; v_trip trips; v_dest destinations; v_dist double precision;
begin
  select * into v_td from trip_destinations where id = p_trip_destination_id;
  if not found then raise exception 'destination row not found' using errcode = '22023'; end if;
  if v_td.status = 'arrived' then return v_td; end if;

  select * into v_trip from trips where id = v_td.trip_id;
  select * into v_dest from destinations where id = v_td.destination_id;
  if not (app.has_perm('trips.manage') or v_trip.rep_id = app.rep_id()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  if p_lat is null or p_lng is null then raise exception 'GPS required' using errcode = '22023'; end if;

  v_dist := app.distance_m(p_lat, p_lng, v_dest.lat, v_dest.lng);
  if v_dest.lat is not null and v_dist > v_dest.radius_m and not app.has_perm('trips.manage') then
    raise exception 'outside destination radius: % m (limit % m)', round(v_dist), v_dest.radius_m using errcode = '22023';
  end if;

  update trip_destinations set status = 'arrived', arrived_at = now(), arrival_lat = p_lat,
         arrival_lng = p_lng, arrival_accuracy_m = p_accuracy, geo_verified = (v_dest.lat is not null)
   where id = p_trip_destination_id returning * into v_td;
  update trips set work_state = 'at_destination' where id = v_trip.id and work_state <> 'all_destinations_done';
  return v_td;
end $$;

-- ---------------------------------------------------------------- dues
create or replace function app.compute_dues(p_season uuid, p_rep uuid, p_from date, p_to date)
returns due_entries language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_local_rate numeric := coalesce((app.setting('dues.local_trip', p_season) #>> '{}')::numeric, 50);
  v_travel_rate numeric := coalesce((app.setting('dues.travel_trip', p_season) #>> '{}')::numeric, 75);
  v_base_hours numeric := coalesce((app.setting('dues.base_hours', p_season) #>> '{}')::numeric, 8);
  v_hour_rate numeric := coalesce((app.setting('dues.overtime_hour', p_season) #>> '{}')::numeric, 0);
  v_local int; v_travel int; v_hours numeric; v_total numeric; v_row due_entries; d date;
begin
  if not app.has_perm('dues.manage') then raise exception 'not allowed' using errcode = '42501'; end if;
  for d in select gs::date from generate_series(p_from, p_to, interval '1 day') gs loop
    select count(*) filter (where t.trip_type = 'local'),
           count(*) filter (where t.trip_type = 'travel')
      into v_local, v_travel
      from trips t where t.rep_id = p_rep and t.work_date = d and t.status in ('departed','returned','closed');
    select coalesce(sum(greatest(0, extract(epoch from (t.closed_at - t.started_at)) / 3600 - v_base_hours)), 0)
      into v_hours
      from trips t where t.rep_id = p_rep and t.work_date = d and t.closed_at is not null;
    v_total := v_local * v_local_rate + v_travel * v_travel_rate + round(v_hours, 2) * v_hour_rate;
    insert into due_entries (season_id, rep_id, work_date, local_trips, travel_trips, overtime_hours, total)
    values (p_season, p_rep, d, v_local, v_travel, round(v_hours, 2), v_total)
    on conflict (rep_id, work_date) do update
      set local_trips = excluded.local_trips, travel_trips = excluded.travel_trips,
          overtime_hours = excluded.overtime_hours, total = excluded.total, computed_at = now()
    returning * into v_row;
  end loop;
  return v_row;
end $$;

-- ---------------------------------------------------------------- evaluation total
create or replace function app.eval_total() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_total numeric; v_bad record;
begin
  select coalesce(sum(es.score), 0) into v_total from evaluation_scores es where es.evaluation_id = new.evaluation_id;
  select es.score, ec.max_score, ec.label_ar into v_bad
    from evaluation_scores es join evaluation_criteria ec on ec.id = es.criterion_id
   where es.evaluation_id = new.evaluation_id and (es.score < 0 or es.score > ec.max_score) limit 1;
  if found then
    raise exception 'score % out of range for % (max %)', v_bad.score, v_bad.label_ar, v_bad.max_score using errcode = '22023';
  end if;
  update evaluations set total = v_total, updated_at = now() where id = new.evaluation_id;
  return new;
end $$;

drop trigger if exists eval_total_calc on evaluation_scores;
create trigger eval_total_calc after insert or update on evaluation_scores
  for each row execute function app.eval_total();

-- ---------------------------------------------------------------- first admin
create or replace function app.bootstrap_admin(p_user uuid, p_name text) returns users
language plpgsql security definer set search_path = public, pg_temp as $$
declare v users;
begin
  if exists (select 1 from users where role = 'super_admin') then
    raise exception 'a super admin already exists' using errcode = '42501';
  end if;
  insert into users (id, display_name, role) values (p_user, p_name, 'super_admin') returning * into v;
  return v;
end $$;
