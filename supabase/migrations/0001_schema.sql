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
