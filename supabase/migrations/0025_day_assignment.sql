-- ٢٥: توزيع اليوم — خطة لكل مندوب بتاريخ (مخزن + عربية + وجهات مرتبة)، وبتتحوّل لرحلة فعلية يوم التنفيذ.

create table if not exists day_plans (
  id uuid primary key default gen_random_uuid(),
  season_id uuid not null references seasons(id) on delete cascade,
  rep_id uuid not null references reps(id) on delete cascade,
  work_date date not null,
  warehouse_id uuid references warehouses(id),
  vehicle_id uuid references vehicles(id),
  destination_ids uuid[] not null default '{}',
  note text,
  created_by uuid,
  updated_at timestamptz not null default now(),
  unique (rep_id, work_date)
);
create index if not exists day_plans_date on day_plans(work_date);

-- الخطة بتحل محل التوزيع التلقائي لما الرحلة تتعمل (وقت تسجيل الوصول)
create or replace function app.apply_day_plan()
returns trigger language plpgsql security definer set search_path = public, pg_temp as $$
declare p day_plans; v_seq int := 0; v_dest uuid;
begin
  select * into p from day_plans where rep_id = new.rep_id and work_date = new.work_date;
  if not found then return new; end if;
  update trips set vehicle_id = coalesce(vehicle_id, p.vehicle_id) where id = new.id;
  if coalesce(array_length(p.destination_ids, 1), 0) > 0 then
    delete from trip_destinations where trip_id = new.id and status = 'planned' and arrived_at is null;
    foreach v_dest in array p.destination_ids loop
      v_seq := v_seq + 1;
      insert into trip_destinations (trip_id, destination_id, seq) values (new.id, v_dest, v_seq);
    end loop;
  end if;
  return new;
end $$;

drop trigger if exists apply_day_plan on trips;
create trigger apply_day_plan after insert on trips
for each row execute function app.apply_day_plan();

create or replace function app.set_day_assignment(
  p_rep uuid, p_date date, p_warehouse uuid, p_vehicle uuid,
  p_destination_ids uuid[] default null, p_arrival time default null,
  p_departure time default null, p_grace integer default 10, p_note text default null)
returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_rep reps; v_plan day_plans; v_trip trips; v_trip_id uuid; v_seq int := 0; v_dest uuid;
begin
  if not (app.has_perm('schedules.manage') or app.is_super()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  select * into v_rep from reps where id = p_rep;
  if not found then raise exception 'rep not found' using errcode = 'P0002'; end if;
  if v_rep.status <> 'active' then raise exception 'rep is not active' using errcode = '22023'; end if;
  if p_warehouse is not null then
    perform 1 from warehouses where id = p_warehouse and season_id = v_rep.season_id and is_active;
    if not found then raise exception 'warehouse not in this season' using errcode = '22023'; end if;
  end if;
  if p_vehicle is not null then
    perform 1 from vehicles where id = p_vehicle and season_id = v_rep.season_id;
    if not found then raise exception 'vehicle not in this season' using errcode = '22023'; end if;
  end if;
  if p_grace is null or p_grace < 0 or p_grace > 120 then raise exception 'grace minutes out of range' using errcode = '22023'; end if;
  if p_destination_ids is not null then
    perform 1 from destinations where id = any(p_destination_ids) and season_id = v_rep.season_id;
  end if;

  perform set_config('app.audit_reason', coalesce(p_note, 'توزيع اليوم'), true);

  insert into day_plans (season_id, rep_id, work_date, warehouse_id, vehicle_id, destination_ids, note, created_by, updated_at)
  values (v_rep.season_id, p_rep, p_date, p_warehouse, p_vehicle, coalesce(p_destination_ids, '{}'), p_note, app.uid(), now())
  on conflict (rep_id, work_date) do update
    set warehouse_id = excluded.warehouse_id, vehicle_id = excluded.vehicle_id,
        destination_ids = excluded.destination_ids, note = excluded.note, updated_at = now()
  returning * into v_plan;

  if p_arrival is not null then
    insert into daily_schedules (season_id, rep_id, work_date, required_arrival_at, required_departure_at, grace_minutes, note, created_by, updated_by)
    values (v_rep.season_id, p_rep, p_date, p_arrival, p_departure, p_grace, p_note, app.uid(), app.uid())
    on conflict (rep_id, work_date) do update
      set required_arrival_at = excluded.required_arrival_at,
          required_departure_at = excluded.required_departure_at,
          grace_minutes = excluded.grace_minutes,
          note = excluded.note, updated_by = app.uid(), updated_at = now();
  end if;

  -- لو التاريخ النهاردة: نجهّز الرحلة فورًا
  if p_date = current_date then
    select * into v_trip from trips where rep_id = p_rep and work_date = p_date and status in ('open','departed') limit 1;
    if found then
      update trips set warehouse_id = coalesce(p_warehouse, warehouse_id),
                       vehicle_id = coalesce(p_vehicle, vehicle_id)
       where id = v_trip.id returning id into v_trip_id;
      if coalesce(array_length(v_plan.destination_ids, 1), 0) > 0 then
        delete from trip_destinations where trip_id = v_trip_id and status = 'planned' and arrived_at is null;
        foreach v_dest in array v_plan.destination_ids loop
          v_seq := v_seq + 1;
          insert into trip_destinations (trip_id, destination_id, seq) values (v_trip_id, v_dest, v_seq);
        end loop;
      end if;
    else
      insert into trips (season_id, rep_id, warehouse_id, vehicle_id, work_date, status, work_state)
      values (v_rep.season_id, p_rep, p_warehouse, p_vehicle, p_date, 'open', 'not_started')
      returning id into v_trip_id;
      if coalesce(array_length(v_plan.destination_ids, 1), 0) > 0 then
        delete from trip_destinations where trip_id = v_trip_id and status = 'planned' and arrived_at is null;
        foreach v_dest in array v_plan.destination_ids loop
          v_seq := v_seq + 1;
          insert into trip_destinations (trip_id, destination_id, seq) values (v_trip_id, v_dest, v_seq);
        end loop;
      end if;
    end if;
  end if;

  return v_plan.id;
end $$;

create or replace function app.clear_day_assignment(p_rep uuid, p_date date)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare v_trip trips; v_visits int;
begin
  if not (app.has_perm('schedules.manage') or app.is_super()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  perform set_config('app.audit_reason', 'إلغاء توزيع اليوم', true);
  select count(*) into v_visits from warehouse_visits where rep_id = p_rep and work_date = p_date;
  if v_visits > 0 then
    raise exception 'المندوب بدأ يومه بالفعل — مش ممكن إلغاء التوزيع' using errcode = '22023';
  end if;
  select * into v_trip from trips where rep_id = p_rep and work_date = p_date and status in ('open','departed') limit 1;
  if found then
    delete from trip_destinations where trip_id = v_trip.id;
    delete from trips where id = v_trip.id;
  end if;
  delete from day_plans where rep_id = p_rep and work_date = p_date;
  delete from daily_schedules where rep_id = p_rep and work_date = p_date;
end $$;

create or replace function app.day_assignments(p_season uuid, p_date date)
returns jsonb language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(jsonb_agg(x), '[]'::jsonb) from (
    select jsonb_build_object(
      'rep_id', r.id, 'code', r.code, 'name', r.full_name, 'phone', r.phone,
      'plan_id', p.id,
      'trip_id', t.id,
      'warehouse_id', coalesce(p.warehouse_id, t.warehouse_id),
      'warehouse_name', coalesce(wp.name, wt.name),
      'vehicle_id', coalesce(p.vehicle_id, t.vehicle_id),
      'vehicle_plate', coalesce(vp.plate_no, vt.plate_no),
      'arrival', ds.required_arrival_at,
      'departure', ds.required_departure_at,
      'grace', ds.grace_minutes,
      'note', coalesce(p.note, ds.note),
      'started', exists (select 1 from warehouse_visits wv where wv.rep_id = r.id and wv.work_date = p_date),
      'destinations', coalesce((
        select jsonb_agg(jsonb_build_object('id', d.id, 'name', d.name, 'seq', x.ord) order by x.ord)
          from unnest(coalesce(p.destination_ids, '{}')) with ordinality as x(dest_id, ord)
          join destinations d on d.id = x.dest_id), '[]'::jsonb)
    ) as x
    from reps r
    left join day_plans p on p.rep_id = r.id and p.work_date = p_date
    left join trips t on t.rep_id = r.id and t.work_date = p_date and t.status in ('open','departed')
    left join warehouses wp on wp.id = p.warehouse_id
    left join warehouses wt on wt.id = t.warehouse_id
    left join vehicles vp on vp.id = p.vehicle_id
    left join vehicles vt on vt.id = t.vehicle_id
    left join daily_schedules ds on ds.rep_id = r.id and ds.work_date = p_date
    where r.season_id = p_season and r.status = 'active'
  ) s $$;

create or replace function public.set_day_assignment(
  p_rep uuid, p_date date, p_warehouse uuid, p_vehicle uuid,
  p_destination_ids uuid[] default null, p_arrival time default null,
  p_departure time default null, p_grace integer default 10, p_note text default null)
returns uuid language sql security definer set search_path = public, pg_temp as $$
  select app.set_day_assignment(p_rep, p_date, p_warehouse, p_vehicle, p_destination_ids, p_arrival, p_departure, p_grace, p_note) $$;

create or replace function public.clear_day_assignment(p_rep uuid, p_date date)
returns void language sql security definer set search_path = public, pg_temp as $$ select app.clear_day_assignment(p_rep, p_date) $$;

create or replace function public.day_assignments(p_season uuid, p_date date)
returns jsonb language sql stable security definer set search_path = public, pg_temp as $$ select app.day_assignments(p_season, p_date) $$;

grant execute on function public.set_day_assignment(uuid, date, uuid, uuid, uuid[], time, time, integer, text) to authenticated;
grant execute on function public.clear_day_assignment(uuid, date) to authenticated;
grant execute on function public.day_assignments(uuid, date) to authenticated;
