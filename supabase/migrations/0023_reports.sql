-- ETOILE — 0023: تقارير القسم ٢٠ (Reports & Analytics).
-- كل تقرير دالة واحدة ترجع JSON، والفلاتر (الموسم + من/إلى) بتتمرر لها.
-- التصدير: CSV من المتصفح، وPDF بالطباعة (قيد معروف: مفيش توليد PDF على السيرفر في الخطة المجانية).

-- ١) تقرير المخازن
create or replace function app.report_warehouse(p_season uuid, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v jsonb;
begin
  if not (app.has_perm('trips.view') or app.is_super()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(o order by wh_name), '[]'::jsonb) into v from (
    select jsonb_build_object(
      'warehouse_id', w.id, 'name', w.name, 'code', w.code,
      'reps', (select count(*) from reps r where r.warehouse_id = w.id and r.season_id = p_season and r.status = 'active'),
      'arrivals', count(v_.id),
      'late', count(*) filter (where coalesce(v_.late_minutes,0) > 0),
      'avg_wait_minutes', round(avg(extract(epoch from (vi.first_in - v_.arrived_at))/60)
                                filter (where v_.arrived_at is not null and vi.first_in is not null))::int,
      'avg_load_minutes', round(avg(extract(epoch from (le.first_end - vi.first_in))/60)
                                 filter (where vi.first_in is not null and le.first_end is not null))::int,
      'departures', (select count(*) from trips t where t.warehouse_id = w.id and t.season_id = p_season
                      and t.work_date between p_from and p_to and t.departed_at is not null),
      'destinations_planned', (select count(*) from trip_destinations td join trips t on t.id = td.trip_id
                                where t.warehouse_id = w.id and t.season_id = p_season and t.work_date between p_from and p_to),
      'destinations_done', (select count(*) from trip_destinations td join trips t on t.id = td.trip_id
                             where t.warehouse_id = w.id and t.season_id = p_season and t.work_date between p_from and p_to
                               and td.status = 'arrived'),
      'returns_qty', (select coalesce(sum(rt.quantity),0) from returns rt join reps r on r.id = rt.rep_id
                       where r.warehouse_id = w.id and rt.season_id = p_season and rt.recorded_at::date between p_from and p_to)
    ) as o, w.name as wh_name
    from warehouses w
    left join warehouse_visits v_ on v_.warehouse_id = w.id and v_.work_date between p_from and p_to
    left join lateral (select min(te.occurred_at) as first_in from trip_events te join trips t on t.id = te.trip_id
                        where t.rep_id = v_.rep_id and t.work_date = v_.work_date and te.stage = 'vehicle_in') vi on true
    left join lateral (select min(te.occurred_at) as first_end from trip_events te join trips t on t.id = te.trip_id
                        where t.rep_id = v_.rep_id and t.work_date = v_.work_date and te.stage = 'load_end') le on true
    where w.season_id = p_season and w.is_active
    group by w.id, w.name, w.code
  ) s;
  return v;
end $$;

-- ٢) تقرير الرحلات
create or replace function app.report_trips(p_season uuid, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v jsonb;
begin
  if not (app.has_perm('trips.view') or app.is_super()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(o order by d, rep_name), '[]'::jsonb) into v from (
    select jsonb_build_object(
      'trip_id', t.id, 'work_date', t.work_date, 'rep_id', t.rep_id,
      'full_name', r.full_name, 'code', r.code, 'warehouse', w.name,
      'state', t.work_state::text,
      'departed_at', t.departed_at, 'returned_at', t.returned_at, 'closed_at', t.closed_at,
      'duration_minutes', case when t.started_at is not null
        then round(extract(epoch from (coalesce(t.closed_at, t.returned_at, now()) - t.started_at))/60)::int end,
      'destinations_total', (select count(*) from trip_destinations td where td.trip_id = t.id),
      'destinations_done', (select count(*) from trip_destinations td where td.trip_id = t.id and td.status = 'arrived'),
      'returns_count', (select count(*) from returns rt where rt.trip_id = t.id),
      'returns_qty', (select coalesce(sum(rt.quantity),0) from returns rt where rt.trip_id = t.id)
    ) as o, t.work_date as d, r.full_name as rep_name
    from trips t
    join reps r on r.id = t.rep_id
    left join warehouses w on w.id = t.warehouse_id
    where t.season_id = p_season and t.work_date between p_from and p_to and t.status <> 'cancelled'
  ) s;
  return v;
end $$;

-- ٣) تقرير الوجهات
create or replace function app.report_destinations(p_season uuid, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v jsonb;
begin
  if not (app.has_perm('trips.view') or app.is_super()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(o order by planned_n desc, dest_name), '[]'::jsonb) into v from (
    select jsonb_build_object(
      'destination_id', d.id, 'name', d.name, 'address', d.address,
      'planned', count(td.id) filter (where t.id is not null),
      'arrived', count(td.id) filter (where t.id is not null and td.status = 'arrived'),
      'skipped', count(td.id) filter (where t.id is not null and td.status = 'skipped'),
      'avg_delay_minutes', round(avg(extract(epoch from (td.arrived_at - td.planned_arrival_at))/60)
                                  filter (where td.arrived_at is not null and td.planned_arrival_at is not null))::int,
      'returns_count', (select count(*) from returns rt where rt.destination_id = d.id and rt.recorded_at::date between p_from and p_to),
      'returns_qty', (select coalesce(sum(rt.quantity),0) from returns rt where rt.destination_id = d.id and rt.recorded_at::date between p_from and p_to)
    ) as o, d.name as dest_name, count(td.id) filter (where t.id is not null) as planned_n
    from destinations d
    left join trip_destinations td on td.destination_id = d.id
    left join trips t on t.id = td.trip_id and t.work_date between p_from and p_to
    where d.season_id = p_season
    group by d.id, d.name, d.address
  ) s;
  return v;
end $$;

-- ٤) تقرير المرتجعات
create or replace function app.report_returns(p_season uuid, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v jsonb;
begin
  if not (app.has_perm('trips.view') or app.is_super()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  select jsonb_build_object(
    'by_reason', coalesce((
      select jsonb_agg(o order by cnt desc) from (
        select jsonb_build_object('reason', coalesce(rr.name, 'بدون سبب'), 'count', count(*),
                                  'quantity', coalesce(sum(rt.quantity),0)) as o, count(*) as cnt
        from returns rt left join return_reasons rr on rr.id = rt.reason_id
        where rt.season_id = p_season and rt.recorded_at::date between p_from and p_to
        group by rr.name) s), '[]'::jsonb),
    'by_destination', coalesce((
      select jsonb_agg(o order by cnt desc) from (
        select jsonb_build_object('destination', coalesce(d.name, rt.place_name, 'غير محدد'), 'count', count(*),
                                  'quantity', coalesce(sum(rt.quantity),0)) as o, count(*) as cnt
        from returns rt left join destinations d on d.id = rt.destination_id
        where rt.season_id = p_season and rt.recorded_at::date between p_from and p_to
        group by coalesce(d.name, rt.place_name, 'غير محدد')) s), '[]'::jsonb),
    'by_day', coalesce((
      select jsonb_agg(o order by d) from (
        select jsonb_build_object('day', rt.recorded_at::date, 'count', count(*),
                                  'quantity', coalesce(sum(rt.quantity),0)) as o, rt.recorded_at::date as d
        from returns rt
        where rt.season_id = p_season and rt.recorded_at::date between p_from and p_to
        group by rt.recorded_at::date) s), '[]'::jsonb),
    'by_status', coalesce((
      select jsonb_agg(o) from (
        select jsonb_build_object('status', rt.status::text, 'count', count(*)) as o
        from returns rt
        where rt.season_id = p_season and rt.recorded_at::date between p_from and p_to
        group by rt.status) s), '[]'::jsonb)
  ) into v;
  return v;
end $$;

-- ٥) تقرير الحضور والانصراف
create or replace function app.report_attendance(p_season uuid, p_from date, p_to date)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v jsonb;
begin
  if not (app.has_perm('trips.view') or app.is_super()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(o order by rep_code), '[]'::jsonb) into v from (
    select jsonb_build_object(
      'rep_id', r.id, 'full_name', r.full_name, 'code', r.code,
      'days_scheduled', (select count(*) from daily_schedules ds where ds.rep_id = r.id and ds.work_date between p_from and p_to),
      'days_arrived', count(v_.id),
      'late_days', count(*) filter (where coalesce(v_.late_minutes,0) > 0),
      'on_time_days', count(*) filter (where v_.id is not null and coalesce(v_.late_minutes,0) <= 0),
      'total_late_minutes', coalesce(sum(greatest(coalesce(v_.late_minutes,0),0)),0),
      'avg_late_minutes', round(avg(coalesce(v_.late_minutes,0)) filter (where v_.id is not null))::int,
      'avg_arrival', to_char(avg(v_.arrived_at::time), 'HH24:MI'),
      'avg_departure', to_char(avg(t.departed_at::time), 'HH24:MI')
    ) as o, r.code as rep_code
    from reps r
    left join warehouse_visits v_ on v_.rep_id = r.id and v_.work_date between p_from and p_to
    left join trips t on t.rep_id = r.id and t.work_date between p_from and p_to
    where r.season_id = p_season
    group by r.id, r.full_name, r.code
  ) s;
  return v;
end $$;

-- ٦) أداء الموسم التراكمي
create or replace function app.report_season(p_season uuid)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v jsonb;
begin
  if not (app.has_perm('trips.view') or app.is_super()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(o order by rep_code), '[]'::jsonb) into v from (
    select jsonb_build_object(
      'rep_id', r.id, 'full_name', r.full_name, 'code', r.code,
      'days_arrived', (select count(*) from warehouse_visits w where w.rep_id = r.id),
      'trips', (select count(*) from trips t where t.rep_id = r.id and t.status <> 'cancelled'),
      'destinations_total', (select count(*) from trip_destinations td join trips t on t.id = td.trip_id where t.rep_id = r.id),
      'destinations_done', (select count(*) from trip_destinations td join trips t on t.id = td.trip_id
                             where t.rep_id = r.id and td.status = 'arrived'),
      'hours_worked', coalesce((select round(sum(extract(epoch from (coalesce(t.closed_at, t.returned_at, now()) - t.started_at))/3600)::numeric, 1)
                                 from trips t where t.rep_id = r.id and t.started_at is not null), 0),
      'dues_total', (select coalesce(sum(de.total),0) from due_entries de where de.rep_id = r.id),
      'avg_evaluation', (select round(avg(e.total)::numeric, 1) from evaluations e where e.rep_id = r.id),
      'evaluations_count', (select count(*) from evaluations e where e.rep_id = r.id),
      'returns_count', (select count(*) from returns rt where rt.rep_id = r.id),
      'returns_qty', (select coalesce(sum(rt.quantity),0) from returns rt where rt.rep_id = r.id),
      'late_days', (select count(*) from warehouse_visits w where w.rep_id = r.id and coalesce(w.late_minutes,0) > 0)
    ) as o, r.code as rep_code
    from reps r
    where r.season_id = p_season
  ) s;
  return v;
end $$;

-- ٧) الترتيب (أفضل/أقل حسب متوسط التقييم، ومعاه كل المناديب)
create or replace function app.report_ranking(p_season uuid)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v jsonb;
begin
  if not (app.has_perm('trips.view') or app.is_super()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(o order by rank), '[]'::jsonb) into v from (
    select jsonb_build_object(
      'rank', row_number() over (order by avg_eval desc nulls last, done desc),
      'rep_id', rep_id, 'full_name', full_name, 'code', code,
      'avg_evaluation', avg_eval, 'evaluations', evals,
      'destinations_done', done, 'returns_qty', ret_qty, 'late_days', late_days
    ) as o, row_number() over (order by avg_eval desc nulls last, done desc) as rank
    from (
      select r.id as rep_id, r.full_name, r.code,
             (select round(avg(e.total)::numeric, 1) from evaluations e where e.rep_id = r.id) as avg_eval,
             (select count(*) from evaluations e where e.rep_id = r.id) as evals,
             (select count(*) from trip_destinations td join trips t on t.id = td.trip_id
               where t.rep_id = r.id and td.status = 'arrived') as done,
             (select coalesce(sum(rt.quantity),0) from returns rt where rt.rep_id = r.id) as ret_qty,
             (select count(*) from warehouse_visits w where w.rep_id = r.id and coalesce(w.late_minutes,0) > 0) as late_days
      from reps r where r.season_id = p_season
    ) x
  ) s;
  return v;
end $$;

-- ٨) مقارنة موسمين
create or replace function app.report_compare(p_season_a uuid, p_season_b uuid)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v jsonb;
begin
  if not (app.has_perm('trips.view') or app.is_super()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  select jsonb_build_object(
    'a', (select jsonb_build_object(
      'id', s.id, 'name', s.name, 'type', s.type::text, 'status', s.status::text,
      'reps', (select count(*) from reps r where r.season_id = s.id),
      'trips', (select count(*) from trips t where t.season_id = s.id and t.status <> 'cancelled'),
      'destinations_done', (select count(*) from trip_destinations td join trips t on t.id = td.trip_id
                             where t.season_id = s.id and td.status = 'arrived'),
      'returns_qty', (select coalesce(sum(rt.quantity),0) from returns rt where rt.season_id = s.id),
      'dues_total', (select coalesce(sum(de.total),0) from due_entries de where de.season_id = s.id),
      'avg_evaluation', (select round(avg(e.total)::numeric, 1) from evaluations e where e.season_id = s.id),
      'avg_wait_minutes', (select round(avg(extract(epoch from (te.occurred_at - w.arrived_at))/60))::int
                            from warehouse_visits w join trips t on t.rep_id = w.rep_id and t.work_date = w.work_date
                            join trip_events te on te.trip_id = t.id and te.stage = 'vehicle_in'
                           where w.season_id = s.id),
      'avg_load_minutes', (select round(avg(extract(epoch from (le.occurred_at - vi.occurred_at))/60))::int
                            from trips t
                            join trip_events vi on vi.trip_id = t.id and vi.stage = 'vehicle_in'
                            join trip_events le on le.trip_id = t.id and le.stage = 'load_end'
                           where t.season_id = s.id)
    ) from seasons s where s.id = p_season_a),
    'b', (select jsonb_build_object(
      'id', s.id, 'name', s.name, 'type', s.type::text, 'status', s.status::text,
      'reps', (select count(*) from reps r where r.season_id = s.id),
      'trips', (select count(*) from trips t where t.season_id = s.id and t.status <> 'cancelled'),
      'destinations_done', (select count(*) from trip_destinations td join trips t on t.id = td.trip_id
                             where t.season_id = s.id and td.status = 'arrived'),
      'returns_qty', (select coalesce(sum(rt.quantity),0) from returns rt where rt.season_id = s.id),
      'dues_total', (select coalesce(sum(de.total),0) from due_entries de where de.season_id = s.id),
      'avg_evaluation', (select round(avg(e.total)::numeric, 1) from evaluations e where e.season_id = s.id),
      'avg_wait_minutes', (select round(avg(extract(epoch from (te.occurred_at - w.arrived_at))/60))::int
                            from warehouse_visits w join trips t on t.rep_id = w.rep_id and t.work_date = w.work_date
                            join trip_events te on te.trip_id = t.id and te.stage = 'vehicle_in'
                           where w.season_id = s.id),
      'avg_load_minutes', (select round(avg(extract(epoch from (le.occurred_at - vi.occurred_at))/60))::int
                            from trips t
                            join trip_events vi on vi.trip_id = t.id and vi.stage = 'vehicle_in'
                            join trip_events le on le.trip_id = t.id and le.stage = 'load_end'
                           where t.season_id = s.id)
    ) from seasons s where s.id = p_season_b)
  ) into v;
  return v;
end $$;

-- واجهة عامة للتطبيق
create or replace function public.report_warehouse(p_season uuid, p_from date, p_to date)
returns jsonb language sql as $$ select app.report_warehouse(p_season, p_from, p_to) $$;
create or replace function public.report_trips(p_season uuid, p_from date, p_to date)
returns jsonb language sql as $$ select app.report_trips(p_season, p_from, p_to) $$;
create or replace function public.report_destinations(p_season uuid, p_from date, p_to date)
returns jsonb language sql as $$ select app.report_destinations(p_season, p_from, p_to) $$;
create or replace function public.report_returns(p_season uuid, p_from date, p_to date)
returns jsonb language sql as $$ select app.report_returns(p_season, p_from, p_to) $$;
create or replace function public.report_attendance(p_season uuid, p_from date, p_to date)
returns jsonb language sql as $$ select app.report_attendance(p_season, p_from, p_to) $$;
create or replace function public.report_season(p_season uuid)
returns jsonb language sql as $$ select app.report_season(p_season) $$;
create or replace function public.report_ranking(p_season uuid)
returns jsonb language sql as $$ select app.report_ranking(p_season) $$;
create or replace function public.report_compare(p_season_a uuid, p_season_b uuid)
returns jsonb language sql as $$ select app.report_compare(p_season_a, p_season_b) $$;

grant execute on function public.report_warehouse(uuid,date,date) to authenticated;
grant execute on function public.report_trips(uuid,date,date) to authenticated;
grant execute on function public.report_destinations(uuid,date,date) to authenticated;
grant execute on function public.report_returns(uuid,date,date) to authenticated;
grant execute on function public.report_attendance(uuid,date,date) to authenticated;
grant execute on function public.report_season(uuid) to authenticated;
grant execute on function public.report_ranking(uuid) to authenticated;
grant execute on function public.report_compare(uuid,uuid) to authenticated;
