-- ETOILE SEASON MANAGEMENT — 0001 schema
-- Postgres / Supabase. Idempotent where practical.
create schema if not exists app;
-- gen_random_uuid() and sha256() are core in PG13+, no extension needed

create type app_role as enum ('super_admin','season_manager','warehouse_supervisor','rep');
create type season_type as enum ('ramadan','mawlid','other');
create type season_status as enum ('draft','active','closed','archived');
create type rep_status as enum ('active','suspended','archived');
create type time_source as enum ('device','server','manual_admin');
create type trip_status as enum ('open','departed','returned','closed','cancelled');
create type trip_stage as enum ('vehicle_in','load_start','load_end','vehicle_lock','departure','return_to_warehouse','day_closed');
create type destination_status as enum ('planned','arrived','skipped');
create type return_status as enum ('pending','approved','rejected');
create type alert_severity as enum ('info','warning','critical');
create type work_state as enum ('not_started','arrived_warehouse','vehicle_in','loading','load_done','locked','departed','en_route','at_destination','all_destinations_done','back_at_warehouse','day_closed');

-- ---------------------------------------------------------------- users & perms
create table permissions (
  code text primary key,
  label_ar text not null,
  category text not null default 'general'
);

create table role_permissions (
  role app_role not null,
  permission_code text not null references permissions(code) on delete cascade,
  primary key (role, permission_code)
);

create table user_permission_overrides (
  user_id uuid not null,
  permission_code text not null references permissions(code) on delete cascade,
  allowed boolean not null,
  primary key (user_id, permission_code)
);

-- profile row per Supabase auth user
create table users (
  id uuid primary key,
  email text,
  display_name text not null,
  role app_role not null,
  warehouse_id uuid,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  created_by uuid,
  updated_at timestamptz not null default now()
);

create table user_sessions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references users(id) on delete cascade,
  device_label text,
  user_agent text,
  ip text,
  started_at timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  revoked_at timestamptz,
  revoke_reason text
);

-- ---------------------------------------------------------------- seasons
create table seasons (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  type season_type not null default 'other',
  starts_on date not null,
  ends_on date not null,
  status season_status not null default 'draft',
  work_start time,
  work_end time,
  settings jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  created_by uuid,
  archived_at timestamptz,
  constraint seasons_dates check (ends_on >= starts_on)
);
create unique index seasons_one_active on seasons (status) where status = 'active';

create table shifts (
  id uuid primary key default gen_random_uuid(),
  season_id uuid not null references seasons(id) on delete cascade,
  name text not null,
  starts_at time not null,
  ends_at time not null,
  is_active boolean not null default true,
  unique (season_id, name)
);

create table warehouses (
  id uuid primary key default gen_random_uuid(),
  season_id uuid references seasons(id) on delete cascade,
  code text,
  name text not null,
  address text,
  lat double precision,
  lng double precision,
  geofence_radius_m integer not null default 150,
  departure_distance_m integer not null default 500,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);
create index warehouses_season on warehouses(season_id);

create table reps (
  id uuid primary key default gen_random_uuid(),
  season_id uuid not null references seasons(id) on delete cascade,
  code text,
  full_name text not null,
  phone text,
  shift_id uuid references shifts(id) on delete set null,
  warehouse_id uuid references warehouses(id) on delete set null,
  status rep_status not null default 'active',
  user_id uuid references users(id) on delete set null,
  max_destinations integer not null default 3,
  note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  archived_at timestamptz
);
create unique index reps_code_unique on reps (season_id, code) where code is not null;
create index reps_season on reps(season_id);
create index reps_warehouse on reps(warehouse_id);

-- manager-set attendance time for one rep on one day
create table daily_schedules (
  id uuid primary key default gen_random_uuid(),
  season_id uuid not null references seasons(id) on delete cascade,
  rep_id uuid not null references reps(id) on delete cascade,
  work_date date not null,
  required_arrival_at time not null,
  required_departure_at time,
  grace_minutes integer not null default 10,
  note text,
  created_by uuid,
  updated_by uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (rep_id, work_date)
);
create index daily_schedules_date on daily_schedules(work_date);

create table vehicles (
  id uuid primary key default gen_random_uuid(),
  season_id uuid not null references seasons(id) on delete cascade,
  rep_id uuid references reps(id) on delete set null,
  warehouse_id uuid references warehouses(id) on delete set null,
  plate_no text,
  capacity_units integer,
  is_active boolean not null default true
);

create table trips (
  id uuid primary key default gen_random_uuid(),
  season_id uuid not null references seasons(id) on delete cascade,
  rep_id uuid not null references reps(id) on delete cascade,
  warehouse_id uuid references warehouses(id) on delete set null,
  vehicle_id uuid references vehicles(id) on delete set null,
  work_date date not null default current_date,
  status trip_status not null default 'open',
  trip_type text not null default 'local' check (trip_type in ('local','travel')),
  work_state work_state not null default 'not_started',
  started_at timestamptz,
  departed_at timestamptz,
  returned_at timestamptz,
  closed_at timestamptz,
  created_at timestamptz not null default now()
);
create index trips_rep_date on trips(rep_id, work_date);
create unique index trips_one_open_per_rep on trips (rep_id) where status in ('open','departed');

create table destinations (
  id uuid primary key default gen_random_uuid(),
  season_id uuid not null references seasons(id) on delete cascade,
  name text not null,
  address text,
  lat double precision,
  lng double precision,
  radius_m integer not null default 120,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table trip_destinations (
  id uuid primary key default gen_random_uuid(),
  trip_id uuid not null references trips(id) on delete cascade,
  destination_id uuid not null references destinations(id) on delete restrict,
  seq integer not null,
  planned_arrival_at timestamptz,
  arrived_at timestamptz,
  arrival_lat double precision,
  arrival_lng double precision,
  arrival_accuracy_m double precision,
  geo_verified boolean,
  status destination_status not null default 'planned',
  unique (trip_id, seq)
);

create table warehouse_visits (
  id uuid primary key default gen_random_uuid(),
  season_id uuid not null references seasons(id) on delete cascade,
  rep_id uuid not null references reps(id) on delete cascade,
  warehouse_id uuid not null references warehouses(id) on delete restrict,
  work_date date not null default current_date,
  arrived_at timestamptz not null default now(),
  lat double precision,
  lng double precision,
  accuracy_m double precision,
  distance_m double precision,
  geo_verified boolean not null default false,
  late_minutes integer,
  device_time timestamptz,
  clock_skew_seconds integer,
  time_source time_source not null default 'server',
  client_event_id uuid not null,
  sync_received_at timestamptz not null default now()
);
create unique index warehouse_visits_client_event on warehouse_visits (client_event_id);
create unique index warehouse_visits_one_per_day on warehouse_visits (rep_id, work_date);

create table trip_events (
  id uuid primary key default gen_random_uuid(),
  trip_id uuid not null references trips(id) on delete cascade,
  stage trip_stage not null,
  occurred_at timestamptz not null default now(),
  device_time timestamptz,
  clock_skew_seconds integer,
  time_source time_source not null default 'server',
  lat double precision,
  lng double precision,
  accuracy_m double precision,
  distance_from_warehouse_m double precision,
  recorded_by uuid,
  note text,
  client_event_id uuid not null,
  sync_received_at timestamptz not null default now(),
  unique (trip_id, stage)
);
create unique index trip_events_client_event on trip_events (client_event_id);

create table gps_points (
  id bigserial primary key,
  trip_id uuid references trips(id) on delete cascade,
  rep_id uuid not null references reps(id) on delete cascade,
  recorded_at timestamptz not null,
  received_at timestamptz not null default now(),
  lat double precision not null,
  lng double precision not null,
  accuracy_m double precision,
  speed_mps double precision,
  heading_deg double precision,
  battery_pct integer,
  is_mock boolean,
  client_event_id uuid not null
);
create unique index gps_points_client_event on gps_points (client_event_id);
create index gps_points_trip_time on gps_points (trip_id, recorded_at desc);

create table return_reasons (
  id uuid primary key default gen_random_uuid(),
  season_id uuid references seasons(id) on delete cascade,
  name text not null,
  is_active boolean not null default true
);

create table returns (
  id uuid primary key default gen_random_uuid(),
  season_id uuid not null references seasons(id) on delete cascade,
  rep_id uuid not null references reps(id) on delete cascade,
  trip_id uuid references trips(id) on delete set null,
  trip_destination_id uuid references trip_destinations(id) on delete set null,
  destination_id uuid references destinations(id) on delete set null,
  place_name text,
  return_type text,
  product_name text,
  quantity numeric(12,2) not null default 1,
  reason_id uuid references return_reasons(id) on delete set null,
  reason_note text,
  notes text,
  photo_path text,
  lat double precision,
  lng double precision,
  recorded_at timestamptz not null default now(),
  device_time timestamptz,
  status return_status not null default 'pending',
  approved_by uuid,
  approved_at timestamptz,
  correction_requested boolean not null default false,
  correction_note text,
  client_event_id uuid not null,
  sync_received_at timestamptz not null default now()
);
create unique index returns_client_event on returns (client_event_id);
create index returns_rep on returns (rep_id, recorded_at desc);

create table evaluation_criteria (
  id uuid primary key default gen_random_uuid(),
  season_id uuid references seasons(id) on delete cascade,
  code text not null,
  label_ar text not null,
  max_score numeric(6,2) not null,
  sort_order integer not null default 0,
  is_active boolean not null default true,
  unique (season_id, code)
);

create table evaluations (
  id uuid primary key default gen_random_uuid(),
  season_id uuid not null references seasons(id) on delete cascade,
  rep_id uuid not null references reps(id) on delete cascade,
  eval_date date not null,
  total numeric(6,2) not null default 0,
  note text,
  entered_by uuid not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (rep_id, eval_date)
);

create table evaluation_scores (
  evaluation_id uuid not null references evaluations(id) on delete cascade,
  criterion_id uuid not null references evaluation_criteria(id) on delete restrict,
  score numeric(6,2) not null,
  primary key (evaluation_id, criterion_id)
);

create table due_entries (
  id uuid primary key default gen_random_uuid(),
  season_id uuid not null references seasons(id) on delete cascade,
  rep_id uuid not null references reps(id) on delete cascade,
  work_date date not null,
  local_trips integer not null default 0,
  travel_trips integer not null default 0,
  overtime_hours numeric(6,2) not null default 0,
  bonus numeric(10,2) not null default 0,
  deduction numeric(10,2) not null default 0,
  total numeric(10,2) not null default 0,
  computed_at timestamptz not null default now(),
  adjusted_by uuid,
  adjust_reason text,
  unique (rep_id, work_date)
);

create table alert_rules (
  id uuid primary key default gen_random_uuid(),
  season_id uuid references seasons(id) on delete cascade,
  type text not null,
  severity alert_severity not null default 'warning',
  threshold_minutes integer,
  recipients jsonb not null default '[]'::jsonb,
  is_active boolean not null default true,
  unique (season_id, type)
);

create table alerts (
  id uuid primary key default gen_random_uuid(),
  season_id uuid not null references seasons(id) on delete cascade,
  rep_id uuid references reps(id) on delete cascade,
  type text not null,
  severity alert_severity not null default 'warning',
  title text not null,
  payload jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  acknowledged_by uuid,
  acknowledged_at timestamptz
);
create index alerts_open on alerts (season_id, created_at desc) where acknowledged_at is null;

create table notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references users(id) on delete cascade,
  alert_id uuid references alerts(id) on delete cascade,
  channel text not null default 'in_app',
  title text,
  body text,
  status text not null default 'pending',
  sent_at timestamptz,
  read_at timestamptz,
  error text,
  created_at timestamptz not null default now()
);

create table devices (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references users(id) on delete cascade,
  label text,
  platform text,
  push_token text,
  app_version text,
  last_seen_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);

create table settings (
  id uuid primary key default gen_random_uuid(),
  season_id uuid references seasons(id) on delete cascade,
  key text not null,
  value jsonb not null,
  updated_by uuid,
  updated_at timestamptz not null default now(),
  unique (season_id, key)
);
create unique index settings_global_key on settings (key) where season_id is null;

-- ---------------------------------------------------------------- audit
create table audit_log (
  id bigserial primary key,
  occurred_at timestamptz not null default now(),
  actor_user_id uuid,
  actor_role app_role,
  action text not null,
  table_name text,
  record_id text,
  old_data jsonb,
  new_data jsonb,
  reason text,
  source text,
  ip text,
  prev_hash text,
  hash text
);
create index audit_log_time on audit_log (occurred_at desc);
create index audit_log_table on audit_log (table_name, record_id);
-- ETOILE — 0002: RLS + privileges. Deny by default, allow by policy.
-- PostgREST roles: anon, authenticated, service_role.

revoke all on all tables in schema public from anon;
grant usage on schema public to authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant usage, select on all sequences in schema public to authenticated;

-- ---------------------------------------------------------------- helpers
create or replace function app.uid() returns uuid
language sql stable as $$
  select nullif(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub', '')::uuid
$$;

create or replace function app.current_user_row() returns users
language sql stable security definer set search_path = public, pg_temp as $$
  select u.* from users u where u.id = app.uid()
$$;

create or replace function app.current_role() returns app_role
language sql stable security definer set search_path = public, pg_temp as $$
  select u.role from users u where u.id = app.uid() and u.is_active
$$;

create or replace function app.is_super() returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce((select u.role = 'super_admin' and u.is_active from users u where u.id = app.uid()), false)
$$;

create or replace function app.warehouse_id() returns uuid
language sql stable security definer set search_path = public, pg_temp as $$
  select u.warehouse_id from users u where u.id = app.uid()
$$;

create or replace function app.rep_id() returns uuid
language sql stable security definer set search_path = public, pg_temp as $$
  select r.id from reps r where r.user_id = app.uid() and r.status = 'active'
$$;

create or replace function app.has_perm(p_code text) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select case
    when app.is_super() then true
    else coalesce(
      (select o.allowed from user_permission_overrides o
        where o.user_id = app.uid() and o.permission_code = p_code),
      exists (select 1 from users u
              join role_permissions rp on rp.role = u.role
              where u.id = app.uid() and u.is_active and rp.permission_code = p_code)
    )
  end
$$;

grant usage on schema app to authenticated, anon;
grant execute on all functions in schema app to authenticated;

-- ---------------------------------------------------------------- users
alter table users enable row level security;
create policy users_self_read on users for select to authenticated
  using (id = app.uid() or app.has_perm('users.view'));
create policy users_manage on users for all to authenticated
  using (app.has_perm('users.manage')) with check (app.has_perm('users.manage'));

alter table user_sessions enable row level security;
create policy sessions_self on user_sessions for select to authenticated
  using (user_id = app.uid() or app.has_perm('users.manage'));
create policy sessions_manage on user_sessions for all to authenticated
  using (app.has_perm('users.manage')) with check (app.has_perm('users.manage'));

alter table permissions enable row level security;
create policy perms_read on permissions for select to authenticated using (true);
create policy perms_write on permissions for all to authenticated
  using (app.is_super()) with check (app.is_super());

alter table role_permissions enable row level security;
create policy role_perms_read on role_permissions for select to authenticated using (app.has_perm('users.manage') or true);
create policy role_perms_write on role_permissions for all to authenticated
  using (app.has_perm('permissions.manage')) with check (app.has_perm('permissions.manage'));

alter table user_permission_overrides enable row level security;
create policy upo_read on user_permission_overrides for select to authenticated
  using (user_id = app.uid() or app.has_perm('users.manage'));
create policy upo_write on user_permission_overrides for all to authenticated
  using (app.has_perm('permissions.manage')) with check (app.has_perm('permissions.manage'));

-- ---------------------------------------------------------------- seasons & config
alter table seasons enable row level security;
create policy seasons_read on seasons for select to authenticated using (true);
create policy seasons_write on seasons for all to authenticated
  using (app.has_perm('seasons.manage')) with check (app.has_perm('seasons.manage'));

alter table shifts enable row level security;
create policy shifts_read on shifts for select to authenticated using (true);
create policy shifts_write on shifts for all to authenticated
  using (app.has_perm('seasons.manage')) with check (app.has_perm('seasons.manage'));

alter table warehouses enable row level security;
create policy warehouses_read on warehouses for select to authenticated using (true);
create policy warehouses_write on warehouses for all to authenticated
  using (app.has_perm('warehouses.manage')) with check (app.has_perm('warehouses.manage'));

alter table settings enable row level security;
create policy settings_read on settings for select to authenticated using (true);
create policy settings_write on settings for all to authenticated
  using (app.has_perm('settings.manage')) with check (app.has_perm('settings.manage'));

alter table return_reasons enable row level security;
create policy reasons_read on return_reasons for select to authenticated using (true);
create policy reasons_write on return_reasons for all to authenticated
  using (app.has_perm('seasons.manage')) with check (app.has_perm('seasons.manage'));

alter table destinations enable row level security;
create policy dest_read on destinations for select to authenticated using (true);
create policy dest_write on destinations for all to authenticated
  using (app.has_perm('destinations.manage')) with check (app.has_perm('destinations.manage'));

-- ---------------------------------------------------------------- reps
alter table reps enable row level security;
create policy reps_read on reps for select to authenticated using (
  app.has_perm('reps.view')
  or user_id = app.uid()
  or (app.current_role() = 'warehouse_supervisor' and warehouse_id = app.warehouse_id())
);
create policy reps_write on reps for all to authenticated
  using (app.has_perm('reps.manage')) with check (app.has_perm('reps.manage'));

alter table daily_schedules enable row level security;
create policy ds_read on daily_schedules for select to authenticated using (
  app.has_perm('schedules.view') or rep_id = app.rep_id()
);
create policy ds_write on daily_schedules for all to authenticated
  using (app.has_perm('schedules.manage')) with check (app.has_perm('schedules.manage'));

alter table vehicles enable row level security;
create policy vehicles_read on vehicles for select to authenticated using (
  app.has_perm('warehouse.view') or rep_id = app.rep_id()
);
create policy vehicles_write on vehicles for all to authenticated
  using (app.has_perm('warehouse.manage')) with check (app.has_perm('warehouse.manage'));

-- ---------------------------------------------------------------- operations
alter table trips enable row level security;
create policy trips_read on trips for select to authenticated using (
  app.has_perm('trips.view')
  or rep_id = app.rep_id()
  or (app.current_role() = 'warehouse_supervisor' and warehouse_id = app.warehouse_id())
);
create policy trips_admin_write on trips for all to authenticated
  using (app.has_perm('trips.manage')) with check (app.has_perm('trips.manage'));

alter table trip_destinations enable row level security;
create policy td_read on trip_destinations for select to authenticated using (
  exists (select 1 from trips t where t.id = trip_id
          and (app.has_perm('trips.view') or t.rep_id = app.rep_id()
               or (app.current_role() = 'warehouse_supervisor' and t.warehouse_id = app.warehouse_id())))
);
create policy td_write on trip_destinations for all to authenticated
  using (app.has_perm('trips.manage')) with check (app.has_perm('trips.manage'));

alter table warehouse_visits enable row level security;
create policy wv_read on warehouse_visits for select to authenticated using (
  app.has_perm('trips.view') or rep_id = app.rep_id()
  or (app.current_role() = 'warehouse_supervisor' and warehouse_id = app.warehouse_id())
);
create policy wv_admin_write on warehouse_visits for all to authenticated
  using (app.has_perm('trips.manage')) with check (app.has_perm('trips.manage'));

alter table trip_events enable row level security;
create policy te_read on trip_events for select to authenticated using (
  exists (select 1 from trips t where t.id = trip_id
          and (app.has_perm('trips.view') or t.rep_id = app.rep_id()
               or (app.current_role() = 'warehouse_supervisor' and t.warehouse_id = app.warehouse_id())))
);
create policy te_admin_write on trip_events for all to authenticated
  using (app.has_perm('trips.manage')) with check (app.has_perm('trips.manage'));

alter table gps_points enable row level security;
create policy gps_read on gps_points for select to authenticated using (
  app.has_perm('gps.view') or rep_id = app.rep_id()
);
create policy gps_rep_insert on gps_points for insert to authenticated
  with check (rep_id = app.rep_id());
create policy gps_admin_write on gps_points for all to authenticated
  using (app.has_perm('gps.view')) with check (app.has_perm('gps.view'));

alter table returns enable row level security;
create policy returns_read on returns for select to authenticated using (
  app.has_perm('returns.view') or rep_id = app.rep_id()
);
create policy returns_admin_write on returns for all to authenticated
  using (app.has_perm('returns.manage')) with check (app.has_perm('returns.manage'));

-- ---------------------------------------------------------------- scoring & money
alter table evaluation_criteria enable row level security;
create policy ec_read on evaluation_criteria for select to authenticated using (true);
create policy ec_write on evaluation_criteria for all to authenticated
  using (app.has_perm('evaluations.manage')) with check (app.has_perm('evaluations.manage'));

alter table evaluations enable row level security;
create policy eval_read on evaluations for select to authenticated using (
  app.has_perm('evaluations.view') or rep_id = app.rep_id()
);
create policy eval_write on evaluations for all to authenticated
  using (app.has_perm('evaluations.manage')) with check (app.has_perm('evaluations.manage'));

alter table evaluation_scores enable row level security;
create policy es_read on evaluation_scores for select to authenticated using (
  exists (select 1 from evaluations e where e.id = evaluation_id
          and (app.has_perm('evaluations.view') or e.rep_id = app.rep_id()))
);
create policy es_write on evaluation_scores for all to authenticated
  using (app.has_perm('evaluations.manage')) with check (app.has_perm('evaluations.manage'));

alter table due_entries enable row level security;
create policy dues_read on due_entries for select to authenticated using (
  app.has_perm('dues.view') or rep_id = app.rep_id()
);
create policy dues_write on due_entries for all to authenticated
  using (app.has_perm('dues.manage')) with check (app.has_perm('dues.manage'));

-- ---------------------------------------------------------------- alerts
alter table alert_rules enable row level security;
create policy ar_read on alert_rules for select to authenticated using (app.has_perm('alerts.manage'));
create policy ar_write on alert_rules for all to authenticated
  using (app.has_perm('alerts.manage')) with check (app.has_perm('alerts.manage'));

alter table alerts enable row level security;
create policy alerts_read on alerts for select to authenticated using (
  app.has_perm('alerts.view') or rep_id = app.rep_id()
);
create policy alerts_write on alerts for all to authenticated
  using (app.has_perm('alerts.manage')) with check (app.has_perm('alerts.manage'));

alter table notifications enable row level security;
create policy notif_self on notifications for select to authenticated using (user_id = app.uid());
create policy notif_update on notifications for update to authenticated
  using (user_id = app.uid()) with check (user_id = app.uid());

alter table devices enable row level security;
create policy devices_self on devices for all to authenticated
  using (user_id = app.uid()) with check (user_id = app.uid());

-- ---------------------------------------------------------------- audit: append only
alter table audit_log enable row level security;
create policy audit_read on audit_log for select to authenticated using (app.has_perm('audit.view'));
-- no insert/update/delete policy for clients: rows are written by triggers and definer functions only
revoke update, delete, truncate on audit_log from authenticated, anon;
revoke insert on audit_log from authenticated, anon;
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
-- ETOILE — 0004: permission catalog, role defaults, evaluation criteria, settings, reasons.

insert into permissions (code, label_ar, category) values
  ('seasons.manage','إدارة المواسم','seasons'),
  ('reps.view','عرض المناديب','reps'),
  ('reps.manage','إدارة المناديب','reps'),
  ('schedules.view','عرض المواعيد اليومية','schedules'),
  ('schedules.manage','تعديل المواعيد اليومية','schedules'),
  ('warehouses.manage','إدارة المخازن','warehouses'),
  ('warehouse.view','عرض مركز المخازن','warehouses'),
  ('warehouse.manage','تشغيل المخزن والتحميل','warehouses'),
  ('destinations.manage','إدارة الوجهات','trips'),
  ('trips.view','متابعة الرحلات','trips'),
  ('trips.manage','تعديل الرحلات والمراحل','trips'),
  ('gps.view','مشاهدة الخريطة والمواقع','gps'),
  ('returns.view','عرض المرتجعات','returns'),
  ('returns.manage','اعتماد المرتجعات','returns'),
  ('evaluations.view','عرض التقييمات','evaluations'),
  ('evaluations.manage','إدخال وتعديل التقييمات','evaluations'),
  ('dues.view','عرض المستحقات','dues'),
  ('dues.manage','حساب وتعديل المستحقات','dues'),
  ('alerts.view','عرض التنبيهات','alerts'),
  ('alerts.manage','إدارة قواعد التنبيهات','alerts'),
  ('reports.view','التقارير والتحليلات','reports'),
  ('settings.manage','إعدادات النظام','settings'),
  ('users.view','عرض المستخدمين','users'),
  ('users.manage','إدارة المستخدمين','users'),
  ('permissions.manage','إدارة الصلاحيات','users'),
  ('audit.view','سجل التعديلات','audit'),
  ('ai.use','استخدام المساعد','ai')
on conflict (code) do nothing;

insert into role_permissions (role, permission_code)
select 'season_manager', code from permissions
 where code in ('seasons.manage','reps.view','reps.manage','schedules.view','schedules.manage',
                'warehouses.manage','destinations.manage','trips.view','trips.manage','gps.view',
                'warehouse.view','returns.view','returns.manage','evaluations.view',
                'evaluations.manage','dues.view','dues.manage','alerts.view','alerts.manage',
                'reports.view','audit.view','ai.use')
on conflict do nothing;

insert into role_permissions (role, permission_code)
select 'warehouse_supervisor', code from permissions
 where code in ('warehouse.view','warehouse.manage','trips.view')
on conflict do nothing;

-- evaluation criteria: total 100, per the season sheet
insert into evaluation_criteria (season_id, code, label_ar, max_score, sort_order) values
  (null,'delivery','دقة التسليم',30,1),
  (null,'punctuality','المواعيد',15,2),
  (null,'instructions','التعليمات',15,3),
  (null,'appearance','المظهر',10,4),
  (null,'behavior','السلوك',10,5),
  (null,'returns','المرتجعات',10,6),
  (null,'communication','التواصل',5,7),
  (null,'competitiveness','التنافسي',5,8)
on conflict do nothing;

insert into settings (season_id, key, value) values
  (null,'dues.local_trip','50'::jsonb),
  (null,'dues.travel_trip','75'::jsonb),
  (null,'dues.base_hours','8'::jsonb),
  (null,'dues.overtime_hour','0'::jsonb),
  (null,'gps.min_accuracy_m','150'::jsonb),
  (null,'gps.background_tracking','false'::jsonb),
  (null,'gps.point_interval_seconds','60'::jsonb),
  (null,'ai.enabled','false'::jsonb),
  (null,'ai.mode','"catalog"'::jsonb),
  (null,'sync.retention_days','30'::jsonb),
  (null,'backup.keep_days','7'::jsonb),
  (null,'branding.app_name','"ETOILE SEASON MANAGEMENT"'::jsonb)
on conflict do nothing;

insert into return_reasons (season_id, name) values
  (null,'تالف'),(null,'زيادة كمية'),(null,'طلب العميل ملغي'),(null,'خطأ في التحميل'),(null,'قريب انتهاء الصلاحية')
on conflict do nothing;
-- ETOILE — 0005: admin operations (reps, seasons, daily schedule) + safe rep lookup.
-- Every mutation checks permission in the database, writes an audit reason, and validates input.

create table if not exists login_attempts (
  id bigserial primary key,
  code text,
  ip text,
  success boolean not null default false,
  attempted_at timestamptz not null default now()
);
create index if not exists login_attempts_code_time on login_attempts (code, attempted_at desc);
alter table login_attempts enable row level security;
revoke all on login_attempts from authenticated, anon;

-- ---------------------------------------------------------------- seasons
create or replace function app.create_season(
  p_name text, p_type season_type, p_starts date, p_ends date,
  p_work_start time default null, p_work_end time default null)
returns seasons
language plpgsql security definer set search_path = public, pg_temp as $$
declare v seasons;
begin
  if not app.has_perm('seasons.manage') then raise exception 'not allowed' using errcode = '42501'; end if;
  if coalesce(trim(p_name), '') = '' then raise exception 'season name required' using errcode = '22023'; end if;
  if p_ends < p_starts then raise exception 'end date before start date' using errcode = '22023'; end if;
  perform set_config('app.audit_reason', 'create season', true);
  insert into seasons (name, type, starts_on, ends_on, work_start, work_end, created_by)
  values (trim(p_name), p_type, p_starts, p_ends, p_work_start, p_work_end, app.uid())
  returning * into v;
  return v;
end $$;

create or replace function app.activate_season(p_season uuid) returns seasons
language plpgsql security definer set search_path = public, pg_temp as $$
declare v seasons;
begin
  if not app.has_perm('seasons.manage') then raise exception 'not allowed' using errcode = '42501'; end if;
  perform set_config('app.audit_reason', 'activate season', true);
  update seasons set status = 'closed'
   where status = 'active' and id <> p_season;
  update seasons set status = 'active' where id = p_season returning * into v;
  if v.id is null then raise exception 'season not found' using errcode = '22023'; end if;
  return v;
end $$;

-- ---------------------------------------------------------------- reps
create or replace function app.save_rep(
  p_id uuid default null, p_season uuid default null, p_code text default null, p_full_name text default null,
  p_shift uuid default null, p_warehouse uuid default null, p_status rep_status default 'active',
  p_max_destinations integer default null, p_phone text default null)
returns reps
language plpgsql security definer set search_path = public, pg_temp as $$
declare v reps;
begin
  if not app.has_perm('reps.manage') then raise exception 'not allowed' using errcode = '42501'; end if;
  if p_id is null then
    if coalesce(trim(p_full_name), '') = '' then raise exception 'rep name required' using errcode = '22023'; end if;
    if p_season is null then raise exception 'season required' using errcode = '22023'; end if;
    perform set_config('app.audit_reason', 'create rep', true);
    insert into reps (season_id, code, full_name, shift_id, warehouse_id, status, max_destinations, phone)
    values (p_season, nullif(trim(p_code), ''), trim(p_full_name), p_shift, p_warehouse, p_status,
            coalesce(p_max_destinations, 3), p_phone)
    returning * into v;
  else
    perform set_config('app.audit_reason', 'update rep', true);
    update reps set
      code = coalesce(nullif(trim(p_code), ''), code),
      full_name = coalesce(nullif(trim(p_full_name), ''), full_name),
      shift_id = coalesce(p_shift, shift_id),
      warehouse_id = coalesce(p_warehouse, warehouse_id),
      status = coalesce(p_status, status),
      max_destinations = coalesce(p_max_destinations, max_destinations),
      phone = coalesce(p_phone, phone),
      updated_at = now()
    where id = p_id returning * into v;
    if v.id is null then raise exception 'rep not found' using errcode = '22023'; end if;
  end if;
  return v;
end $$;

create or replace function app.archive_rep(p_id uuid, p_reason text default null) returns reps
language plpgsql security definer set search_path = public, pg_temp as $$
declare v reps;
begin
  if not app.has_perm('reps.manage') then raise exception 'not allowed' using errcode = '42501'; end if;
  perform set_config('app.audit_reason', coalesce(p_reason, 'archive rep'), true);
  update reps set status = 'archived', archived_at = now(), updated_at = now()
   where id = p_id returning * into v;
  if v.id is null then raise exception 'rep not found' using errcode = '22023'; end if;
  return v;
end $$;

-- ---------------------------------------------------------------- excel import
-- p_rows: [{"code":"1001","full_name":"أحمد","warehouse":"مخزن السيدة","shift":"صباحي","status":"active"}]
create or replace function app.import_reps(p_season uuid, p_rows jsonb, p_dry_run boolean default true)
returns table (row_no int, code text, full_name text, action text, message text)
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  r jsonb; i int := 0; v_name text; v_code text; v_wh text; v_wh_id uuid; v_shift text; v_shift_id uuid;
  v_status rep_status; v_seen text[] := '{}'; v_existing uuid;
begin
  if not app.has_perm('reps.manage') then raise exception 'not allowed' using errcode = '42501'; end if;
  if jsonb_typeof(p_rows) <> 'array' then raise exception 'rows must be a JSON array' using errcode = '22023'; end if;

  for r in select * from jsonb_array_elements(p_rows) loop
    i := i + 1;
    v_code := nullif(trim(coalesce(r ->> 'code', '')), '');
    v_name := nullif(trim(coalesce(r ->> 'full_name', r ->> 'name', '')), '');
    v_wh := nullif(trim(coalesce(r ->> 'warehouse', '')), '');
    v_shift := nullif(trim(coalesce(r ->> 'shift', '')), '');
    v_status := coalesce(nullif(trim(coalesce(r ->> 'status', '')), '')::rep_status, 'active');

    row_no := i; code := v_code; full_name := v_name; action := 'error'; message := null;

    if v_name is null then
      message := 'الاسم مطلوب';
      return next; continue;
    end if;

    if v_code is not null then
      if v_code = any(v_seen) then
        action := 'duplicate'; message := 'الكود مكرر داخل الملف';
        return next; continue;
      end if;
      v_seen := array_append(v_seen, v_code);
      select rp.id into v_existing from reps rp where rp.season_id = p_season and rp.code = v_code;
    else
      v_existing := null;
      select rp.id into v_existing from reps rp where rp.season_id = p_season and rp.code is null and rp.full_name = v_name;
    end if;

    v_wh_id := null;
    if v_wh is not null then
      select w.id into v_wh_id from warehouses w where w.season_id = p_season and w.name = v_wh;
      if v_wh_id is null then
        action := 'error'; message := 'مخزن غير معروف: ' || v_wh;
        return next; continue;
      end if;
    end if;

    v_shift_id := null;
    if v_shift is not null then
      select sh.id into v_shift_id from shifts sh where sh.season_id = p_season and sh.name = v_shift;
    end if;

    if v_existing is not null then
      action := 'update';
      message := 'موجود بالفعل وسيتم تحديثه';
      if not p_dry_run then
        perform set_config('app.audit_reason', 'excel import update', true);
        update reps rp set full_name = v_name,
                        warehouse_id = coalesce(v_wh_id, rp.warehouse_id),
                        shift_id = coalesce(v_shift_id, rp.shift_id),
                        status = v_status, updated_at = now()
         where rp.id = v_existing;
      end if;
    else
      action := 'insert';
      message := case when v_code is null then 'سجل مؤقت بدون كود' else 'سجل جديد' end;
      if not p_dry_run then
        perform set_config('app.audit_reason', 'excel import insert', true);
        insert into reps (season_id, code, full_name, warehouse_id, shift_id, status)
        values (p_season, v_code, v_name, v_wh_id, v_shift_id, v_status);
      end if;
    end if;
    return next;
  end loop;
end $$;

-- ---------------------------------------------------------------- daily schedule
create or replace function app.set_daily_schedule(
  p_rep uuid, p_date date, p_arrival time, p_grace integer default 10,
  p_departure time default null, p_note text default null)
returns daily_schedules
language plpgsql security definer set search_path = public, pg_temp as $$
declare v daily_schedules; v_season uuid;
begin
  if not app.has_perm('schedules.manage') then raise exception 'not allowed' using errcode = '42501'; end if;
  select season_id into v_season from reps where id = p_rep;
  if v_season is null then raise exception 'rep not found' using errcode = '22023'; end if;
  if p_grace < 0 or p_grace > 120 then raise exception 'grace minutes out of range' using errcode = '22023'; end if;
  perform set_config('app.audit_reason', coalesce(p_note, 'set daily schedule'), true);
  insert into daily_schedules (season_id, rep_id, work_date, required_arrival_at, required_departure_at,
                               grace_minutes, note, created_by, updated_by)
  values (v_season, p_rep, p_date, p_arrival, p_departure, p_grace, p_note, app.uid(), app.uid())
  on conflict (rep_id, work_date) do update
    set required_arrival_at = excluded.required_arrival_at,
        required_departure_at = excluded.required_departure_at,
        grace_minutes = excluded.grace_minutes,
        note = excluded.note,
        updated_by = app.uid(),
        updated_at = now()
  returning * into v;
  return v;
end $$;

-- ---------------------------------------------------------------- login name lookup
create or replace function app.rep_lookup(p_code text, p_ip text default null)
returns table (full_name text, rep_id uuid)
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_attempts int; v_rep reps;
begin
  insert into login_attempts (code, ip) values (left(coalesce(p_code, ''), 40), p_ip);
  select count(*) into v_attempts from login_attempts
   where code = left(coalesce(p_code, ''), 40) and attempted_at > now() - interval '10 minutes';
  if v_attempts > 12 then
    raise exception 'too many attempts, try later' using errcode = '22023';
  end if;
  select * into v_rep from reps
   where code = nullif(trim(p_code), '') and status = 'active'
   limit 1;
  if not found then return; end if;
  full_name := v_rep.full_name;
  rep_id := v_rep.id;
  return next;
end $$;

grant execute on function app.create_season(text, season_type, date, date, time, time) to authenticated;
grant execute on function app.activate_season(uuid) to authenticated;
grant execute on function app.save_rep(uuid, uuid, text, text, uuid, uuid, rep_status, integer, text) to authenticated;
grant execute on function app.archive_rep(uuid, text) to authenticated;
grant execute on function app.import_reps(uuid, jsonb, boolean) to authenticated;
grant execute on function app.set_daily_schedule(uuid, date, time, integer, time, text) to authenticated;
grant execute on function app.rep_lookup(text, text) to anon, authenticated;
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
-- ETOILE — 0008: every auth user gets a profile row.
-- Without this, creating a user in Authentication leaves no row in public.users,
-- and linking a rep to that user fails on the foreign key.

create or replace function app.handle_new_auth_user() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  insert into public.users (id, email, display_name, role)
  values (new.id, new.email,
          coalesce(new.raw_user_meta_data ->> 'full_name', split_part(new.email, '@', 1)),
          coalesce((new.raw_app_meta_data ->> 'role')::app_role, 'rep'))
  on conflict (id) do nothing;
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function app.handle_new_auth_user();

-- one-time backfill for users created before the trigger existed
insert into public.users (id, email, display_name, role)
select u.id, u.email,
       coalesce(u.raw_user_meta_data ->> 'full_name', split_part(u.email, '@', 1)),
       'rep'::app_role
  from auth.users u
 where not exists (select 1 from public.users p where p.id = u.id);
-- ETOILE — 0009: destinations are staged for the rep's day when the trip starts,
-- and the manager gets one call that returns today's numbers.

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

  select * into v_trip from trips where rep_id = v_rep.id and status in ('open','departed');
  if not found then
    insert into trips (season_id, rep_id, warehouse_id, work_date, status, work_state, started_at)
    values (v_rep.season_id, v_rep.id, v_wh.id, current_date, 'open', 'arrived_warehouse', now())
    returning * into v_trip;

    -- stage today's destinations for this rep, up to the manager's limit
    insert into trip_destinations (trip_id, destination_id, seq)
    select v_trip.id, d.id, row_number() over (order by d.name)
      from destinations d
     where d.season_id = v_rep.season_id and d.is_active
     order by d.name
     limit greatest(v_rep.max_destinations, 0);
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

create or replace function app.admin_today()
returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v jsonb; v_season uuid;
begin
  if not (app.has_perm('trips.view') or app.is_super()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  select id into v_season from seasons where status = 'active' limit 1;
  if v_season is null then return jsonb_build_object('season', null); end if;

  select jsonb_build_object(
    'season', (select jsonb_build_object('id', s.id, 'name', s.name) from seasons s where s.id = v_season),
    'reps_total', (select count(*) from reps r where r.season_id = v_season and r.status = 'active'),
    'arrived', (select count(*) from warehouse_visits w where w.season_id = v_season and w.work_date = current_date),
    'late', (select count(*) from warehouse_visits w where w.season_id = v_season and w.work_date = current_date and coalesce(w.late_minutes,0) > 0),
    'not_arrived', (select count(*) from reps r where r.season_id = v_season and r.status = 'active'
                     and not exists (select 1 from warehouse_visits w where w.rep_id = r.id and w.work_date = current_date)),
    'loading', (select count(*) from trips t where t.season_id = v_season and t.work_date = current_date
                 and t.work_state in ('vehicle_in','loading','load_done','locked')),
    'on_road', (select count(*) from trips t where t.season_id = v_season and t.work_date = current_date
                 and t.work_state in ('departed','at_destination')),
    'back', (select count(*) from trips t where t.season_id = v_season and t.work_date = current_date
              and t.work_state in ('back_at_warehouse','day_closed')),
    'destinations_done', (select count(*) from trip_destinations td join trips t on t.id = td.trip_id
                           where t.season_id = v_season and t.work_date = current_date and td.status = 'arrived'),
    'destinations_planned', (select count(*) from trip_destinations td join trips t on t.id = td.trip_id
                              where t.season_id = v_season and t.work_date = current_date),
    'returns_today', (select count(*) from returns r where r.season_id = v_season and r.recorded_at::date = current_date),
    'alerts_open', (select count(*) from alerts a where a.season_id = v_season and a.acknowledged_at is null)
  ) into v;
  return v;
end $$;

create or replace function public.admin_today() returns jsonb language sql as $$ select app.admin_today() $$;
grant execute on function public.admin_today() to authenticated;
-- ETOILE — 0010: the manager picks the season he works on; every dashboard call takes it explicitly.

drop function if exists app.admin_today();
create or replace function app.admin_today(p_season uuid default null)
returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v jsonb; v_season uuid;
begin
  if not (app.has_perm('trips.view') or app.is_super()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  v_season := coalesce(p_season, (select id from seasons where status = 'active' limit 1));
  if v_season is null then return jsonb_build_object('season', null); end if;

  select jsonb_build_object(
    'season', (select jsonb_build_object('id', s.id, 'name', s.name) from seasons s where s.id = v_season),
    'reps_total', (select count(*) from reps r where r.season_id = v_season and r.status = 'active'),
    'arrived', (select count(*) from warehouse_visits w where w.season_id = v_season and w.work_date = current_date),
    'late', (select count(*) from warehouse_visits w where w.season_id = v_season and w.work_date = current_date and coalesce(w.late_minutes,0) > 0),
    'not_arrived', (select count(*) from reps r where r.season_id = v_season and r.status = 'active'
                     and not exists (select 1 from warehouse_visits w where w.rep_id = r.id and w.work_date = current_date)),
    'loading', (select count(*) from trips t where t.season_id = v_season and t.work_date = current_date
                 and t.work_state in ('vehicle_in','loading','load_done','locked')),
    'on_road', (select count(*) from trips t where t.season_id = v_season and t.work_date = current_date
                 and t.work_state in ('departed','at_destination')),
    'back', (select count(*) from trips t where t.season_id = v_season and t.work_date = current_date
              and t.work_state in ('back_at_warehouse','day_closed')),
    'destinations_done', (select count(*) from trip_destinations td join trips t on t.id = td.trip_id
                           where t.season_id = v_season and t.work_date = current_date and td.status = 'arrived'),
    'destinations_planned', (select count(*) from trip_destinations td join trips t on t.id = td.trip_id
                              where t.season_id = v_season and t.work_date = current_date),
    'returns_today', (select count(*) from returns r where r.season_id = v_season and r.recorded_at::date = current_date),
    'alerts_open', (select count(*) from alerts a where a.season_id = v_season and a.acknowledged_at is null)
  ) into v;
  return v;
end $$;

drop function if exists public.admin_today();
create or replace function public.admin_today(p_season uuid default null)
returns jsonb language sql as $$ select app.admin_today(p_season) $$;
grant execute on function public.admin_today(uuid) to authenticated;
