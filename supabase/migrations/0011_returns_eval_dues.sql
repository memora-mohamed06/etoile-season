-- ETOILE — 0011: المرتجعات، التقييم، المستحقات.

-- 1) المندوب بيسجل مرتجع على وجهة من رحلته
create or replace function app.record_return(
  p_trip_destination uuid, p_product text, p_qty numeric, p_reason uuid default null,
  p_note text default null, p_return_type text default 'partial', p_client_event_id uuid default null
) returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare v_rep uuid := app.rep_id(); v_td record; v_season uuid; v_id uuid;
begin
  if v_rep is null then raise exception 'not a rep session' using errcode = '42501'; end if;
  if coalesce(p_qty,0) <= 0 then raise exception 'quantity must be positive'; end if;
  if coalesce(btrim(p_product),'') = '' then raise exception 'product name is required'; end if;

  select td.*, t.rep_id, t.season_id, t.id as trip_id, d.name as place_name into v_td
    from trip_destinations td
    join trips t on t.id = td.trip_id
    left join destinations d on d.id = td.destination_id
   where td.id = p_trip_destination;
  if not found then raise exception 'destination not found' using errcode = 'P0002'; end if;
  if v_td.rep_id <> v_rep then raise exception 'not your trip' using errcode = '42501'; end if;

  if p_client_event_id is not null then
    select id into v_id from returns where client_event_id = p_client_event_id and rep_id = v_rep;
    if v_id is not null then return v_id; end if;
  end if;

  insert into returns (season_id, rep_id, trip_id, trip_destination_id, destination_id, place_name,
                       return_type, product_name, quantity, reason_id, reason_note, notes,
                       lat, lng, device_time, status, client_event_id, sync_received_at)
  values (v_td.season_id, v_rep, v_td.trip_id, v_td.id, v_td.destination_id, v_td.place_name,
          coalesce(p_return_type,'partial'), btrim(p_product), p_qty, p_reason, p_note, p_note,
          null, null, now(), 'pending', coalesce(p_client_event_id, gen_random_uuid()), now())
  returning id into v_id;
  return v_id;
end $$;

-- 2) المدير يراجع المرتجع
create or replace function app.review_return(p_id uuid, p_status return_status, p_note text default null)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not app.has_perm('returns.manage') then raise exception 'not allowed' using errcode = '42501'; end if;
  update returns set status = p_status, approved_by = app.uid(), approved_at = now(),
         notes = coalesce(p_note, notes)
   where id = p_id;
  if not found then raise exception 'return not found' using errcode = 'P0002'; end if;
end $$;

-- 3) التقييم: معايير الموسم + درجة لكل معيار، والمجموع بيتحسب من المعايير
create or replace function app.save_evaluation(p_rep uuid, p_date date, p_scores jsonb, p_note text default null)
returns numeric language plpgsql security definer set search_path = public, pg_temp as $$
declare v_season uuid; v_total numeric := 0; v_eval uuid; k record;
begin
  if not app.has_perm('evaluations.manage') then raise exception 'not allowed' using errcode = '42501'; end if;
  select season_id into v_season from reps where id = p_rep;
  if v_season is null then raise exception 'rep not found' using errcode = 'P0002'; end if;

  insert into evaluations (season_id, rep_id, eval_date, total, note, entered_by)
  values (v_season, p_rep, p_date, 0, p_note, app.uid())
  on conflict (rep_id, eval_date) do update set note = excluded.note, updated_at = now()
  returning id into v_eval;

  delete from evaluation_scores where evaluation_id = v_eval;
  for k in select key, value from jsonb_each_text(p_scores) loop
    declare v_crit uuid := k.key::uuid; v_score numeric := nullif(k.value,'')::numeric;
    begin
      if v_score is null then continue; end if;
      insert into evaluation_scores (evaluation_id, criterion_id, score) values (v_eval, v_crit, v_score);
      v_total := v_total + v_score;
    exception when others then continue;
    end;
  end loop;

  update evaluations set total = v_total, updated_at = now() where id = v_eval;
  return v_total;
end $$;

-- 4) المستحقات لكل المناديب في فترة
create or replace function app.compute_dues_all(p_season uuid, p_from date, p_to date)
returns int language plpgsql security definer set search_path = public, pg_temp as $$
declare r record; n int := 0;
begin
  if not app.has_perm('dues.manage') then raise exception 'not allowed' using errcode = '42501'; end if;
  for r in select id from reps where season_id = p_season and status = 'active' loop
    perform app.compute_dues(p_season, r.id, p_from, p_to);
    n := n + 1;
  end loop;
  return n;
end $$;

-- 5) ملخص المستحقات
create or replace function app.dues_summary(p_season uuid, p_from date, p_to date)
returns jsonb language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(jsonb_agg(x order by x->>'full_name'), '[]'::jsonb) from (
    select jsonb_build_object(
      'rep_id', r.id, 'full_name', r.full_name, 'code', r.code,
      'days', count(d.id),
      'local_trips', coalesce(sum(d.local_trips),0),
      'travel_trips', coalesce(sum(d.travel_trips),0),
      'overtime_hours', coalesce(sum(d.overtime_hours),0),
      'bonus', coalesce(sum(d.bonus),0),
      'deduction', coalesce(sum(d.deduction),0),
      'total', coalesce(sum(d.total),0)
    ) as x
    from reps r left join due_entries d
      on d.rep_id = r.id and d.work_date between p_from and p_to
    where r.season_id = p_season and r.status <> 'archived'
      and (app.has_perm('dues.view') or r.id = app.rep_id())
    group by r.id, r.full_name, r.code
  ) s $$;

-- public wrappers
create or replace function public.record_return(p_trip_destination uuid, p_product text, p_qty numeric,
  p_reason uuid default null, p_note text default null, p_return_type text default 'partial', p_client_event_id uuid default null)
returns uuid language sql as $$ select app.record_return(p_trip_destination, p_product, p_qty, p_reason, p_note, p_return_type, p_client_event_id) $$;

create or replace function public.review_return(p_id uuid, p_status return_status, p_note text default null)
returns void language sql as $$ select app.review_return(p_id, p_status, p_note) $$;

create or replace function public.save_evaluation(p_rep uuid, p_date date, p_scores jsonb, p_note text default null)
returns numeric language sql as $$ select app.save_evaluation(p_rep, p_date, p_scores, p_note) $$;

create or replace function public.compute_dues_all(p_season uuid, p_from date, p_to date)
returns int language sql as $$ select app.compute_dues_all(p_season, p_from, p_to) $$;

create or replace function public.dues_summary(p_season uuid, p_from date, p_to date)
returns jsonb language sql as $$ select app.dues_summary(p_season, p_from, p_to) $$;

grant execute on function public.record_return(uuid,text,numeric,uuid,text,text,uuid) to authenticated;
grant execute on function public.review_return(uuid,return_status,text) to authenticated;
grant execute on function public.save_evaluation(uuid,date,jsonb,text) to authenticated;
grant execute on function public.compute_dues_all(uuid,date,date) to authenticated;
grant execute on function public.dues_summary(uuid,date,date) to authenticated;
