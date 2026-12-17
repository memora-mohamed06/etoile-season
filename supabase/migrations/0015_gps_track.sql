-- ETOILE — 0015: نقاط التتبع في الخلفية.

drop function if exists public.record_gps_point(double precision,double precision,double precision,double precision,double precision,timestamptz,text);
drop function if exists app.record_gps_point(double precision,double precision,double precision,double precision,double precision,timestamptz,text);

create or replace function app.record_gps_point(
  p_lat double precision, p_lng double precision, p_accuracy double precision default null,
  p_speed double precision default null, p_heading double precision default null,
  p_device_time timestamptz default null, p_source text default 'background'
) returns bigint
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_rep uuid := app.rep_id(); v_id bigint;
begin
  if v_rep is null then raise exception 'not a rep session' using errcode = '42501'; end if;
  if p_lat is null or p_lng is null then raise exception 'coordinates are required'; end if;
  if p_lat < -90 or p_lat > 90 or p_lng < -180 or p_lng > 180 then raise exception 'coordinates out of range'; end if;
  insert into gps_points (rep_id, lat, lng, accuracy_m, speed_mps, heading_deg, recorded_at, received_at, client_event_id)
  values (v_rep, p_lat, p_lng, p_accuracy, p_speed, p_heading,
          coalesce(p_device_time, now()), now(), gen_random_uuid())
  returning id into v_id;
  return v_id;
end $$;

create or replace function public.record_gps_point(p_lat double precision, p_lng double precision,
  p_accuracy double precision default null, p_speed double precision default null,
  p_heading double precision default null, p_device_time timestamptz default null, p_source text default 'background')
returns bigint language sql as $$ select app.record_gps_point(p_lat, p_lng, p_accuracy, p_speed, p_heading, p_device_time, p_source) $$;
grant execute on function public.record_gps_point(double precision,double precision,double precision,double precision,double precision,timestamptz,text) to authenticated;
