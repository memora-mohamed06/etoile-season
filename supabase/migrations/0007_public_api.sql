-- ETOILE — 0007: the API surface PostgREST exposes.
-- Business logic stays in schema app; these thin public wrappers are what the client calls.
-- They are security invoker on purpose: the app.* function underneath checks app.uid() and permissions.

create or replace function public.create_season(p_name text, p_type season_type, p_starts date, p_ends date,
  p_work_start time default null, p_work_end time default null)
returns seasons language sql as $$ select app.create_season(p_name, p_type, p_starts, p_ends, p_work_start, p_work_end) $$;

create or replace function public.activate_season(p_season uuid)
returns seasons language sql as $$ select app.activate_season(p_season) $$;

create or replace function public.save_rep(p_id uuid default null, p_season uuid default null, p_code text default null,
  p_full_name text default null, p_shift uuid default null, p_warehouse uuid default null,
  p_status rep_status default 'active', p_max_destinations integer default null, p_phone text default null)
returns reps language sql as $$
  select app.save_rep(p_id, p_season, p_code, p_full_name, p_shift, p_warehouse, p_status, p_max_destinations, p_phone)
$$;

create or replace function public.archive_rep(p_id uuid, p_reason text default null)
returns reps language sql as $$ select app.archive_rep(p_id, p_reason) $$;

create or replace function public.import_reps(p_season uuid, p_rows jsonb, p_dry_run boolean default true)
returns table (row_no int, code text, full_name text, action text, message text)
language sql as $$ select * from app.import_reps(p_season, p_rows, p_dry_run) $$;

create or replace function public.set_daily_schedule(p_rep uuid, p_date date, p_arrival time,
  p_grace integer default 10, p_departure time default null, p_note text default null)
returns daily_schedules language sql as $$
  select app.set_daily_schedule(p_rep, p_date, p_arrival, p_grace, p_departure, p_note)
$$;

create or replace function public.rep_lookup(p_code text, p_ip text default null)
returns table (full_name text, rep_id uuid)
language sql as $$ select * from app.rep_lookup(p_code, p_ip) $$;

create or replace function public.record_arrival(p_warehouse_id uuid, p_lat double precision, p_lng double precision,
  p_accuracy double precision, p_device_time timestamptz, p_client_event_id uuid)
returns warehouse_visits language sql as $$
  select app.record_arrival(p_warehouse_id, p_lat, p_lng, p_accuracy, p_device_time, p_client_event_id)
$$;

create or replace function public.record_stage(p_trip_id uuid, p_stage trip_stage, p_lat double precision default null,
  p_lng double precision default null, p_accuracy double precision default null, p_device_time timestamptz default null,
  p_client_event_id uuid default gen_random_uuid(), p_note text default null)
returns trip_events language sql as $$
  select app.record_stage(p_trip_id, p_stage, p_lat, p_lng, p_accuracy, p_device_time, p_client_event_id, p_note)
$$;

create or replace function public.record_destination_arrival(p_trip_destination_id uuid, p_lat double precision,
  p_lng double precision, p_accuracy double precision default null, p_device_time timestamptz default null)
returns trip_destinations language sql as $$
  select app.record_destination_arrival(p_trip_destination_id, p_lat, p_lng, p_accuracy, p_device_time)
$$;

create or replace function public.skip_destination(p_trip_destination uuid, p_reason text)
returns trip_destinations language sql as $$ select app.skip_destination(p_trip_destination, p_reason) $$;

create or replace function public.assign_destinations(p_trip uuid, p_destination_ids uuid[], p_override_limit boolean default false)
returns int language sql as $$ select app.assign_destinations(p_trip, p_destination_ids, p_override_limit) $$;

create or replace function public.compute_dues(p_season uuid, p_rep uuid, p_from date, p_to date)
returns due_entries language sql as $$ select app.compute_dues(p_season, p_rep, p_from, p_to) $$;

create or replace function public.my_day()
returns jsonb language sql as $$ select app.my_day() $$;

create or replace function public.verify_audit_chain()
returns table (broken_at bigint, total bigint)
language sql as $$ select * from app.verify_audit_chain() $$;

grant execute on all functions in schema public to authenticated, anon;
