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
