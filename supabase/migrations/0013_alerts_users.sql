-- ETOILE — 0013: التنبيهات وقواعدها، وصلاحيات المستخدمين من الواجهة.

-- قواعد افتراضية لو الموسم مالوش قواعد
create or replace function app.ensure_alert_rules(p_season uuid)
returns void language sql security definer set search_path = public, pg_temp as $$
  insert into alert_rules (season_id, type, severity, threshold_minutes, is_active)
  select p_season, t.type, t.sev::alert_severity, t.mins, true
    from (values ('late_arrival','warning',15), ('no_arrival','critical',30),
                 ('return_pending','warning',120), ('long_stop','info',90)) as t(type, sev, mins)
   where not exists (select 1 from alert_rules r where r.season_id = p_season and r.type = t.type) $$;

create or replace function app.eval_alerts(p_season uuid)
returns int language plpgsql security definer set search_path = public, pg_temp as $$
declare n int := 0; r record; v_rep record; v_min int;
begin
  if not (app.has_perm('alerts.manage') or app.is_super()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  perform app.ensure_alert_rules(p_season);

  -- وصل بعد الميعاد + السماح
  for r in select * from alert_rules where season_id = p_season and is_active and type = 'late_arrival' loop
    for v_rep in
      select w.rep_id, w.late_minutes, rp.full_name from warehouse_visits w
        join reps rp on rp.id = w.rep_id
       where w.season_id = p_season and w.work_date = current_date and coalesce(w.late_minutes,0) > r.threshold_minutes
    loop
      if not exists (select 1 from alerts a where a.season_id = p_season and a.rep_id = v_rep.rep_id
                      and a.type = 'late_arrival' and a.created_at::date = current_date) then
        insert into alerts (season_id, rep_id, type, severity, title, payload)
        values (p_season, v_rep.rep_id, 'late_arrival', r.severity,
                'وصول متأخر: ' || v_rep.full_name,
                jsonb_build_object('late_minutes', v_rep.late_minutes, 'threshold', r.threshold_minutes));
        n := n + 1;
      end if;
    end loop;
  end loop;

  -- لسه ما وصلش بعد الميعاد + السماح + المهلة
  for r in select * from alert_rules where season_id = p_season and is_active and type = 'no_arrival' loop
    for v_rep in
      select rp.id as rep_id, rp.full_name, s.required_arrival_at, s.grace_minutes
        from reps rp
        join daily_schedules s on s.rep_id = rp.id and s.work_date = current_date
       where rp.season_id = p_season and rp.status = 'active'
         and not exists (select 1 from warehouse_visits w where w.rep_id = rp.id and w.work_date = current_date)
         and current_time > (s.required_arrival_at + make_interval(mins => coalesce(s.grace_minutes,0) + r.threshold_minutes))
    loop
      if not exists (select 1 from alerts a where a.season_id = p_season and a.rep_id = v_rep.rep_id
                      and a.type = 'no_arrival' and a.created_at::date = current_date) then
        insert into alerts (season_id, rep_id, type, severity, title, payload)
        values (p_season, v_rep.rep_id, 'no_arrival', r.severity,
                'لم يسجل وصول: ' || v_rep.full_name,
                jsonb_build_object('scheduled', v_rep.required_arrival_at, 'grace', v_rep.grace_minutes));
        n := n + 1;
      end if;
    end loop;
  end loop;

  -- مرتجع منتظر أطول من الحد
  for r in select * from alert_rules where season_id = p_season and is_active and type = 'return_pending' loop
    for v_rep in
      select rt.rep_id, rp.full_name, count(*) as cnt
        from returns rt join reps rp on rp.id = rt.rep_id
       where rt.season_id = p_season and rt.status = 'pending'
         and rt.recorded_at < now() - make_interval(mins => r.threshold_minutes)
       group by rt.rep_id, rp.full_name
    loop
      if not exists (select 1 from alerts a where a.season_id = p_season and a.rep_id = v_rep.rep_id
                      and a.type = 'return_pending' and a.created_at::date = current_date) then
        insert into alerts (season_id, rep_id, type, severity, title, payload)
        values (p_season, v_rep.rep_id, 'return_pending', r.severity,
                'مرتجعات منتظرة مراجعة: ' || v_rep.full_name,
                jsonb_build_object('count', v_rep.cnt));
        n := n + 1;
      end if;
    end loop;
  end loop;

  return n;
end $$;

create or replace function app.alerts_list(p_season uuid, p_open_only boolean default true)
returns jsonb language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', a.id, 'type', a.type, 'severity', a.severity, 'title', a.title,
    'payload', a.payload, 'created_at', a.created_at,
    'acknowledged_at', a.acknowledged_at, 'rep_name', r.full_name
  ) order by a.created_at desc), '[]'::jsonb)
  from alerts a left join reps r on r.id = a.rep_id
  where a.season_id = p_season
    and (app.has_perm('alerts.view') or app.is_super())
    and (not p_open_only or a.acknowledged_at is null) $$;

create or replace function app.ack_alert(p_id uuid)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not (app.has_perm('alerts.manage') or app.is_super()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  update alerts set acknowledged_by = app.uid(), acknowledged_at = now() where id = p_id;
  if not found then raise exception 'alert not found' using errcode = 'P0002'; end if;
end $$;

create or replace function app.alert_rules_list(p_season uuid)
returns jsonb language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', r.id, 'type', r.type, 'severity', r.severity,
    'threshold_minutes', r.threshold_minutes, 'is_active', r.is_active) order by r.type), '[]'::jsonb)
  from alert_rules r
  where r.season_id = p_season and (app.has_perm('alerts.view') or app.is_super()) $$;

create or replace function app.set_alert_rule(p_season uuid, p_type text, p_threshold int, p_severity alert_severity, p_active boolean)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not (app.has_perm('alerts.manage') or app.is_super()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  if p_threshold < 0 then raise exception 'threshold must be zero or more'; end if;
  insert into alert_rules (season_id, type, severity, threshold_minutes, is_active)
  values (p_season, p_type, p_severity, p_threshold, p_active)
  on conflict (season_id, type) do update
    set severity = excluded.severity, threshold_minutes = excluded.threshold_minutes, is_active = excluded.is_active;
end $$;

-- ---------------------------------------------------------------- users and permissions
create or replace function app.users_admin()
returns jsonb language sql stable security definer set search_path = public, pg_temp as $$
  select case when not (app.has_perm('users.view') or app.is_super()) then '[]'::jsonb else
  coalesce(jsonb_agg(jsonb_build_object(
    'id', u.id, 'email', u.email, 'display_name', u.display_name, 'role', u.role,
    'is_active', u.is_active,
    'overrides', coalesce((select jsonb_object_agg(o.permission_code, o.allowed)
                             from user_permission_overrides o where o.user_id = u.id), '{}'::jsonb)
  ) order by u.role, u.display_name), '[]'::jsonb) end
  from users u $$;

create or replace function app.permission_catalog()
returns jsonb language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object('code', p.code, 'label_ar', p.label_ar, 'category', p.category)
                            order by p.category, p.code), '[]'::jsonb) from permissions p $$;

create or replace function app.role_permissions_map()
returns jsonb language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce(jsonb_object_agg(rp.role, perms), '{}'::jsonb) from (
    select role, jsonb_agg(permission_code) as perms from role_permissions group by role
  ) rp $$;

create or replace function app.set_user_role(p_user uuid, p_role app_role)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not app.has_perm('users.manage') then raise exception 'not allowed' using errcode = '42501'; end if;
  if p_user = app.uid() then raise exception 'you cannot change your own role' using errcode = '42501'; end if;
  update users set role = p_role, updated_at = now() where id = p_user;
  if not found then raise exception 'user not found' using errcode = 'P0002'; end if;
end $$;

create or replace function app.set_override(p_user uuid, p_perm text, p_allowed boolean)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not app.has_perm('permissions.manage') then raise exception 'not allowed' using errcode = '42501'; end if;
  if p_user = app.uid() then raise exception 'you cannot change your own permissions' using errcode = '42501'; end if;
  if p_allowed is null then
    delete from user_permission_overrides where user_id = p_user and permission_code = p_perm;
  else
    insert into user_permission_overrides (user_id, permission_code, allowed)
    values (p_user, p_perm, p_allowed)
    on conflict (user_id, permission_code) do update set allowed = excluded.allowed;
  end if;
end $$;

create or replace function app.set_user_active(p_user uuid, p_active boolean)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not app.has_perm('users.manage') then raise exception 'not allowed' using errcode = '42501'; end if;
  if p_user = app.uid() then raise exception 'you cannot deactivate yourself' using errcode = '42501'; end if;
  update users set is_active = p_active, updated_at = now() where id = p_user;
  if not found then raise exception 'user not found' using errcode = 'P0002'; end if;
end $$;

-- public wrappers
create or replace function public.eval_alerts(p_season uuid) returns int language sql as $$ select app.eval_alerts(p_season) $$;
create or replace function public.alerts_list(p_season uuid, p_open_only boolean default true) returns jsonb language sql as $$ select app.alerts_list(p_season, p_open_only) $$;
create or replace function public.ack_alert(p_id uuid) returns void language sql as $$ select app.ack_alert(p_id) $$;
create or replace function public.alert_rules_list(p_season uuid) returns jsonb language sql as $$ select app.alert_rules_list(p_season) $$;
create or replace function public.set_alert_rule(p_season uuid, p_type text, p_threshold int, p_severity alert_severity, p_active boolean) returns void language sql as $$ select app.set_alert_rule(p_season, p_type, p_threshold, p_severity, p_active) $$;
create or replace function public.users_admin() returns jsonb language sql as $$ select app.users_admin() $$;
create or replace function public.permission_catalog() returns jsonb language sql as $$ select app.permission_catalog() $$;
create or replace function public.role_permissions_map() returns jsonb language sql as $$ select app.role_permissions_map() $$;
create or replace function public.set_user_role(p_user uuid, p_role app_role) returns void language sql as $$ select app.set_user_role(p_user, p_role) $$;
create or replace function public.set_override(p_user uuid, p_perm text, p_allowed boolean) returns void language sql as $$ select app.set_override(p_user, p_perm, p_allowed) $$;
create or replace function public.set_user_active(p_user uuid, p_active boolean) returns void language sql as $$ select app.set_user_active(p_user, p_active) $$;

grant execute on function public.eval_alerts(uuid) to authenticated;
grant execute on function public.alerts_list(uuid,boolean) to authenticated;
grant execute on function public.ack_alert(uuid) to authenticated;
grant execute on function public.alert_rules_list(uuid) to authenticated;
grant execute on function public.set_alert_rule(uuid,text,int,alert_severity,boolean) to authenticated;
grant execute on function public.users_admin() to authenticated;
grant execute on function public.permission_catalog() to authenticated;
grant execute on function public.role_permissions_map() to authenticated;
grant execute on function public.set_user_role(uuid,app_role) to authenticated;
grant execute on function public.set_override(uuid,text,boolean) to authenticated;
grant execute on function public.set_user_active(uuid,boolean) to authenticated;
