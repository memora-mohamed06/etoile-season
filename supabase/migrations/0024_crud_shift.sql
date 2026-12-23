-- ٢٤: حذف (إيقاف) المخازن والوجهات والعربيات + مدة الوردية بالساعات بدل توقيت ثابت
create or replace function app.set_warehouse_active(p_id uuid, p_active boolean)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not (app.has_perm('warehouses.manage') or app.is_super()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  update warehouses set is_active = p_active where id = p_id;
  if not found then raise exception 'warehouse not found' using errcode = 'P0002'; end if;
end $$;

create or replace function app.delete_destination(p_id uuid)
returns text language plpgsql security definer set search_path = public, pg_temp as $$
declare v_used int;
begin
  if not (app.has_perm('destinations.manage') or app.is_super()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  select count(*) into v_used from trip_destinations where destination_id = p_id;
  if v_used > 0 then
    update destinations set is_active = false where id = p_id;
    return 'archived';
  end if;
  delete from destinations where id = p_id;
  return 'deleted';
end $$;

create or replace function app.delete_vehicle(p_id uuid)
returns text language plpgsql security definer set search_path = public, pg_temp as $$
declare v_used int;
begin
  if not (app.has_perm('vehicles.manage') or app.is_super()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  select count(*) into v_used from trips where vehicle_id = p_id;
  if v_used > 0 then
    update vehicles set is_active = false where id = p_id;
    return 'archived';
  end if;
  delete from vehicles where id = p_id;
  return 'deleted';
end $$;

create or replace function app.delete_warehouse(p_id uuid)
returns text language plpgsql security definer set search_path = public, pg_temp as $$
declare v_used int;
begin
  if not (app.has_perm('warehouses.manage') or app.is_super()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  select (select count(*) from trips where warehouse_id = p_id)
       + (select count(*) from warehouse_visits where warehouse_id = p_id)
       + (select count(*) from reps where warehouse_id = p_id) into v_used;
  if v_used > 0 then
    update warehouses set is_active = false where id = p_id;
    return 'archived';
  end if;
  delete from warehouses where id = p_id;
  return 'deleted';
end $$;

create or replace function app.shift_hours(p_season uuid)
returns numeric language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(
    (select (value)::text::numeric from settings where season_id = p_season and key = 'shift.hours'),
    (select (value)::text::numeric from settings where season_id is null and key = 'shift.hours'),
    8
  ) $$;

update seasons set work_start = null, work_end = null;
insert into settings (season_id, key, value)
select s.id, 'shift.hours', '8'::jsonb from seasons s
on conflict (season_id, key) do nothing;
insert into settings (season_id, key, value) values (null, 'shift.hours', '8'::jsonb)
on conflict (key) where season_id is null do nothing;

create or replace function public.set_warehouse_active(p_id uuid, p_active boolean)
returns void language sql security definer set search_path = public, pg_temp as $$ select app.set_warehouse_active(p_id, p_active) $$;
create or replace function public.delete_destination(p_id uuid)
returns text language sql security definer set search_path = public, pg_temp as $$ select app.delete_destination(p_id) $$;
create or replace function public.delete_vehicle(p_id uuid)
returns text language sql security definer set search_path = public, pg_temp as $$ select app.delete_vehicle(p_id) $$;
create or replace function public.delete_warehouse(p_id uuid)
returns text language sql security definer set search_path = public, pg_temp as $$ select app.delete_warehouse(p_id) $$;
create or replace function public.shift_hours(p_season uuid)
returns numeric language sql stable security definer set search_path = public, pg_temp as $$ select app.shift_hours(p_season) $$;

grant execute on function public.set_warehouse_active(uuid, boolean) to authenticated;
grant execute on function public.delete_destination(uuid) to authenticated;
grant execute on function public.delete_vehicle(uuid) to authenticated;
grant execute on function public.delete_warehouse(uuid) to authenticated;
grant execute on function public.shift_hours(uuid) to authenticated;
