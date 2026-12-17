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
