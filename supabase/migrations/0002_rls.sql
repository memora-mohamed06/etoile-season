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
