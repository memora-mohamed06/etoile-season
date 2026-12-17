-- ETOILE — 0014: إدارة المخازن والوجهات والعربيات وأسعار المستحقات من الواجهة.

create or replace function app.set_setting(p_season uuid, p_key text, p_value jsonb)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not (app.has_perm('settings.manage') or app.is_super()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  insert into settings (season_id, key, value, updated_by, updated_at)
  values (p_season, p_key, p_value, app.uid(), now())
  on conflict (season_id, key) do update
    set value = excluded.value, updated_by = excluded.updated_by, updated_at = now();
end $$;

create or replace function app.settings_list(p_season uuid)
returns jsonb language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(jsonb_object_agg(key, value), '{}'::jsonb) from settings where season_id = p_season $$;

create or replace function app.save_warehouse(p_id uuid, p_season uuid, p_name text, p_code text,
  p_address text, p_lat double precision, p_lng double precision, p_geofence int, p_departure int)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v_id uuid;
begin
  if not (app.has_perm('warehouses.manage') or app.is_super()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  if coalesce(btrim(p_name),'') = '' then raise exception 'warehouse name is required'; end if;
  if p_geofence is not null and (p_geofence < 20 or p_geofence > 5000) then raise exception 'geofence must be between 20 and 5000 metres'; end if;
  if p_id is null then
    insert into warehouses (season_id, name, code, address, lat, lng, geofence_radius_m, departure_distance_m)
    values (p_season, btrim(p_name), p_code, p_address, p_lat, p_lng, coalesce(p_geofence,150), coalesce(p_departure,500))
    returning id into v_id;
  else
    update warehouses set name = btrim(p_name), code = p_code, address = p_address, lat = p_lat, lng = p_lng,
           geofence_radius_m = coalesce(p_geofence, geofence_radius_m),
           departure_distance_m = coalesce(p_departure, departure_distance_m)
     where id = p_id returning id into v_id;
    if v_id is null then raise exception 'warehouse not found' using errcode = 'P0002'; end if;
  end if;
  return v_id;
end $$;

create or replace function app.save_destination(p_id uuid, p_season uuid, p_name text, p_address text,
  p_lat double precision, p_lng double precision, p_radius int)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v_id uuid;
begin
  if not (app.has_perm('destinations.manage') or app.is_super()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  if coalesce(btrim(p_name),'') = '' then raise exception 'destination name is required'; end if;
  if p_id is null then
    insert into destinations (season_id, name, address, lat, lng, radius_m)
    values (p_season, btrim(p_name), p_address, p_lat, p_lng, coalesce(p_radius,120))
    returning id into v_id;
  else
    update destinations set name = btrim(p_name), address = p_address, lat = p_lat, lng = p_lng,
           radius_m = coalesce(p_radius, radius_m)
     where id = p_id returning id into v_id;
    if v_id is null then raise exception 'destination not found' using errcode = 'P0002'; end if;
  end if;
  return v_id;
end $$;

create or replace function app.save_vehicle(p_id uuid, p_season uuid, p_plate text, p_capacity int, p_rep uuid default null)
returns uuid language plpgsql security definer set search_path = public, pg_temp as $$
declare v_id uuid;
begin
  if not (app.has_perm('warehouse.manage') or app.is_super()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  if coalesce(btrim(p_plate),'') = '' then raise exception 'plate number is required'; end if;
  if p_id is null then
    insert into vehicles (season_id, plate_no, capacity_units, rep_id) values (p_season, btrim(p_plate), p_capacity, p_rep)
    returning id into v_id;
  else
    update vehicles set plate_no = btrim(p_plate), capacity_units = p_capacity, rep_id = p_rep
     where id = p_id returning id into v_id;
    if v_id is null then raise exception 'vehicle not found' using errcode = 'P0002'; end if;
  end if;
  return v_id;
end $$;

create or replace function public.set_setting(p_season uuid, p_key text, p_value jsonb) returns void language sql as $$ select app.set_setting(p_season, p_key, p_value) $$;
create or replace function public.settings_list(p_season uuid) returns jsonb language sql as $$ select app.settings_list(p_season) $$;
create or replace function public.save_warehouse(p_id uuid, p_season uuid, p_name text, p_code text, p_address text, p_lat double precision, p_lng double precision, p_geofence int, p_departure int) returns uuid language sql as $$ select app.save_warehouse(p_id, p_season, p_name, p_code, p_address, p_lat, p_lng, p_geofence, p_departure) $$;
create or replace function public.save_destination(p_id uuid, p_season uuid, p_name text, p_address text, p_lat double precision, p_lng double precision, p_radius int) returns uuid language sql as $$ select app.save_destination(p_id, p_season, p_name, p_address, p_lat, p_lng, p_radius) $$;
create or replace function public.save_vehicle(p_id uuid, p_season uuid, p_plate text, p_capacity int, p_rep uuid default null) returns uuid language sql as $$ select app.save_vehicle(p_id, p_season, p_plate, p_capacity, p_rep) $$;

grant execute on function public.set_setting(uuid,text,jsonb) to authenticated;
grant execute on function public.settings_list(uuid) to authenticated;
grant execute on function public.save_warehouse(uuid,uuid,text,text,text,double precision,double precision,int,int) to authenticated;
grant execute on function public.save_destination(uuid,uuid,text,text,double precision,double precision,int) to authenticated;
grant execute on function public.save_vehicle(uuid,uuid,text,int,uuid) to authenticated;
