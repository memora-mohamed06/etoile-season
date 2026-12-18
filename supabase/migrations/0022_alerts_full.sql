-- ETOILE — 0022: بقية أنواع التنبيهات (القسم ١٨ من المواصفات).
-- كل نوع له قاعدة في alert_rules (النوع، الأهمية، مدة السماح، والمستلمين) وبيقدر المدير يعدّلها أو يقفلها.
-- القيد المعروف: "الموقع الوهمي" على الويب ما ينفعش يتكشف بثقة، فبيتبعت كأنماط مشبوهة
-- (نقطة is_mock من التطبيق، أو قفزة مستحيلة، أو دقة مثبتة) مع تنبيه للمدير.

create or replace function app.ensure_alert_rules(p_season uuid)
returns void language sql security definer set search_path = public, pg_temp as $$
  insert into alert_rules (season_id, type, severity, threshold_minutes, is_active)
  select p_season, t.type, t.sev::alert_severity, t.mins, true
    from (values
      ('late_arrival','warning',15), ('no_arrival','critical',30),
      ('return_pending','warning',120), ('long_stop','info',90),
      ('late_vehicle_in','warning',20), ('late_loading','warning',45),
      ('departure_incomplete','critical',0), ('no_destination_arrival','warning',30),
      ('gps_lost','warning',20), ('location_off','critical',30),
      ('clock_skew','warning',5), ('mock_location','critical',0),
      ('high_returns','warning',3), ('destination_count_violation','warning',0),
      ('concurrent_login','warning',0), ('no_sync','warning',45)
    ) as t(type, sev, mins)
   where not exists (select 1 from alert_rules r where r.season_id = p_season and r.type = t.type) $$;

create or replace function app.eval_alerts(p_season uuid)
returns int language plpgsql security definer set search_path = public, pg_temp as $$
declare n int := 0; r record; v record;
begin
  if not (app.has_perm('alerts.manage') or app.is_super()) then
    raise exception 'not allowed' using errcode = '42501';
  end if;
  perform app.ensure_alert_rules(p_season);

  -- ١ وصل بعد الميعاد
  for r in select * from alert_rules where season_id = p_season and is_active and type = 'late_arrival' loop
    for v in select w.rep_id, w.late_minutes, rp.full_name from warehouse_visits w
               join reps rp on rp.id = w.rep_id
              where w.season_id = p_season and w.work_date = current_date
                and coalesce(w.late_minutes,0) > r.threshold_minutes loop
      if not exists (select 1 from alerts a where a.season_id = p_season and a.rep_id = v.rep_id
                      and a.type = 'late_arrival' and a.created_at::date = current_date) then
        insert into alerts (season_id, rep_id, type, severity, title, payload)
        values (p_season, v.rep_id, 'late_arrival', r.severity, 'وصول متأخر: ' || v.full_name,
                jsonb_build_object('late_minutes', v.late_minutes, 'threshold', r.threshold_minutes));
        n := n + 1;
      end if;
    end loop;
  end loop;

  -- ٢ لسه ما وصلش
  for r in select * from alert_rules where season_id = p_season and is_active and type = 'no_arrival' loop
    for v in select rp.id as rep_id, rp.full_name, s.required_arrival_at, s.grace_minutes
               from reps rp join daily_schedules s on s.rep_id = rp.id and s.work_date = current_date
              where rp.season_id = p_season and rp.status = 'active'
                and not exists (select 1 from warehouse_visits w where w.rep_id = rp.id and w.work_date = current_date)
                and current_time > (s.required_arrival_at + make_interval(mins => coalesce(s.grace_minutes,0) + r.threshold_minutes)) loop
      if not exists (select 1 from alerts a where a.season_id = p_season and a.rep_id = v.rep_id
                      and a.type = 'no_arrival' and a.created_at::date = current_date) then
        insert into alerts (season_id, rep_id, type, severity, title, payload)
        values (p_season, v.rep_id, 'no_arrival', r.severity, 'لم يسجل وصول: ' || v.full_name,
                jsonb_build_object('scheduled', v.required_arrival_at, 'grace', v.grace_minutes));
        n := n + 1;
      end if;
    end loop;
  end loop;

  -- ٣ مرتجع معلّق
  for r in select * from alert_rules where season_id = p_season and is_active and type = 'return_pending' loop
    for v in select rt.rep_id, rp.full_name, count(*) as cnt
               from returns rt join reps rp on rp.id = rt.rep_id
              where rt.season_id = p_season and rt.status = 'pending'
                and rt.recorded_at < now() - make_interval(mins => r.threshold_minutes)
              group by rt.rep_id, rp.full_name loop
      if not exists (select 1 from alerts a where a.season_id = p_season and a.rep_id = v.rep_id
                      and a.type = 'return_pending' and a.created_at::date = current_date) then
        insert into alerts (season_id, rep_id, type, severity, title, payload)
        values (p_season, v.rep_id, 'return_pending', r.severity, 'مرتجعات منتظرة مراجعة: ' || v.full_name,
                jsonb_build_object('count', v.cnt));
        n := n + 1;
      end if;
    end loop;
  end loop;

  -- ٤ تأخر دخول السيارة
  for r in select * from alert_rules where season_id = p_season and is_active and type = 'late_vehicle_in' loop
    for v in select w.rep_id, rp.full_name, w.arrived_at,
                     extract(epoch from (now() - w.arrived_at))/60 as waited
               from warehouse_visits w join reps rp on rp.id = w.rep_id
              where w.season_id = p_season and w.work_date = current_date
                and not exists (select 1 from trips t join trip_events te on te.trip_id = t.id and te.stage = 'vehicle_in'
                                 where t.rep_id = w.rep_id and t.work_date = current_date)
                and now() - w.arrived_at > make_interval(mins => r.threshold_minutes) loop
      if not exists (select 1 from alerts a where a.season_id = p_season and a.rep_id = v.rep_id
                      and a.type = 'late_vehicle_in' and a.created_at::date = current_date) then
        insert into alerts (season_id, rep_id, type, severity, title, payload)
        values (p_season, v.rep_id, 'late_vehicle_in', r.severity, 'مستني يدخل العربية: ' || v.full_name,
                jsonb_build_object('waited_minutes', round(v.waited)::int, 'threshold', r.threshold_minutes));
        n := n + 1;
      end if;
    end loop;
  end loop;

  -- ٥ تأخر التحميل
  for r in select * from alert_rules where season_id = p_season and is_active and type = 'late_loading' loop
    for v in select t.rep_id, rp.full_name, min(te.occurred_at) as started,
                     extract(epoch from (now() - min(te.occurred_at)))/60 as elapsed
               from trips t join reps rp on rp.id = t.rep_id
               join trip_events te on te.trip_id = t.id and te.stage = 'vehicle_in'
              where t.season_id = p_season and t.work_date = current_date
                and not exists (select 1 from trip_events te2 where te2.trip_id = t.id and te2.stage = 'load_end')
              group by t.rep_id, rp.full_name, t.id
             having now() - min(te.occurred_at) > make_interval(mins => r.threshold_minutes) loop
      if not exists (select 1 from alerts a where a.season_id = p_season and a.rep_id = v.rep_id
                      and a.type = 'late_loading' and a.created_at::date = current_date) then
        insert into alerts (season_id, rep_id, type, severity, title, payload)
        values (p_season, v.rep_id, 'late_loading', r.severity, 'تحميل متأخر: ' || v.full_name,
                jsonb_build_object('elapsed_minutes', round(v.elapsed)::int, 'threshold', r.threshold_minutes));
        n := n + 1;
      end if;
    end loop;
  end loop;

  -- ٦ مغادرة من غير استكمال الإجراءات
  for r in select * from alert_rules where season_id = p_season and is_active and type = 'departure_incomplete' loop
    for v in select t.rep_id, rp.full_name, t.departed_at
               from trips t join reps rp on rp.id = t.rep_id
              where t.season_id = p_season and t.work_date = current_date
                and t.departed_at is not null
                and (not exists (select 1 from trip_events te where te.trip_id = t.id and te.stage = 'load_end')
                  or not exists (select 1 from trip_events te where te.trip_id = t.id and te.stage = 'vehicle_lock')) loop
      if not exists (select 1 from alerts a where a.season_id = p_season and a.rep_id = v.rep_id
                      and a.type = 'departure_incomplete' and a.created_at::date = current_date) then
        insert into alerts (season_id, rep_id, type, severity, title, payload)
        values (p_season, v.rep_id, 'departure_incomplete', r.severity, 'غادر قبل استكمال الإجراءات: ' || v.full_name,
                jsonb_build_object('departed_at', v.departed_at));
        n := n + 1;
      end if;
    end loop;
  end loop;

  -- ٧ عدم الوصول للوجهة في ميعادها
  for r in select * from alert_rules where season_id = p_season and is_active and type = 'no_destination_arrival' loop
    for v in select t.rep_id, rp.full_name, d.name as dest, td.planned_arrival_at
               from trip_destinations td
               join trips t on t.id = td.trip_id
               join reps rp on rp.id = t.rep_id
               join destinations d on d.id = td.destination_id
              where t.season_id = p_season and t.work_date = current_date
                and td.status = 'planned' and td.planned_arrival_at is not null
                and now() > td.planned_arrival_at + make_interval(mins => r.threshold_minutes) loop
      if not exists (select 1 from alerts a where a.season_id = p_season and a.rep_id = v.rep_id
                      and a.type = 'no_destination_arrival' and a.created_at::date = current_date) then
        insert into alerts (season_id, rep_id, type, severity, title, payload)
        values (p_season, v.rep_id, 'no_destination_arrival', r.severity,
                'وجهة اتأخرت: ' || v.dest || ' — ' || v.full_name,
                jsonb_build_object('destination', v.dest, 'planned_at', v.planned_arrival_at));
        n := n + 1;
      end if;
    end loop;
  end loop;

  -- ٨ فقدان إشارة GPS أثناء الطريق
  for r in select * from alert_rules where season_id = p_season and is_active and type = 'gps_lost' loop
    for v in select t.rep_id, rp.full_name,
                     (select max(g.recorded_at) from gps_points g where g.rep_id = t.rep_id and g.recorded_at >= current_date) as last_at
               from trips t join reps rp on rp.id = t.rep_id
              where t.season_id = p_season and t.work_date = current_date
                and t.work_state in ('departed','en_route','at_destination','all_destinations_done')
                and coalesce((select max(g.recorded_at) from gps_points g where g.rep_id = t.rep_id and g.recorded_at >= current_date),
                             t.departed_at, now() - interval '1 day') < now() - make_interval(mins => r.threshold_minutes) loop
      if not exists (select 1 from alerts a where a.season_id = p_season and a.rep_id = v.rep_id
                      and a.type = 'gps_lost' and a.created_at::date = current_date) then
        insert into alerts (season_id, rep_id, type, severity, title, payload)
        values (p_season, v.rep_id, 'gps_lost', r.severity, 'إشارة الموقع اتقطعت: ' || v.full_name,
                jsonb_build_object('last_at', v.last_at, 'threshold', r.threshold_minutes));
        n := n + 1;
      end if;
    end loop;
  end loop;

  -- ٩ صلاحية الموقع مقفولة: في الطريق ومفيش ولا نقطة من ساعة المغادرة
  for r in select * from alert_rules where season_id = p_season and is_active and type = 'location_off' loop
    for v in select t.rep_id, rp.full_name, t.departed_at
               from trips t join reps rp on rp.id = t.rep_id
              where t.season_id = p_season and t.work_date = current_date
                and t.departed_at is not null
                and not exists (select 1 from gps_points g where g.rep_id = t.rep_id and g.recorded_at >= t.departed_at)
                and now() - t.departed_at > make_interval(mins => r.threshold_minutes) loop
      if not exists (select 1 from alerts a where a.season_id = p_season and a.rep_id = v.rep_id
                      and a.type = 'location_off' and a.created_at::date = current_date) then
        insert into alerts (season_id, rep_id, type, severity, title, payload)
        values (p_season, v.rep_id, 'location_off', r.severity, 'مفيش نقاط موقع من المغادرة: ' || v.full_name,
                jsonb_build_object('departed_at', v.departed_at));
        n := n + 1;
      end if;
    end loop;
  end loop;

  -- ١٠ تغيير ساعة الجهاز
  for r in select * from alert_rules where season_id = p_season and is_active and type = 'clock_skew' loop
    for v in select t.rep_id, rp.full_name, max(abs(coalesce(te.clock_skew_seconds,0))) as skew
               from trip_events te join trips t on t.id = te.trip_id join reps rp on rp.id = t.rep_id
              where t.season_id = p_season and t.work_date = current_date
              group by t.rep_id, rp.full_name
             having max(abs(coalesce(te.clock_skew_seconds,0))) > r.threshold_minutes * 60 loop
      if not exists (select 1 from alerts a where a.season_id = p_season and a.rep_id = v.rep_id
                      and a.type = 'clock_skew' and a.created_at::date = current_date) then
        insert into alerts (season_id, rep_id, type, severity, title, payload)
        values (p_season, v.rep_id, 'clock_skew', r.severity, 'فرق في ساعة الجهاز: ' || v.full_name,
                jsonb_build_object('skew_seconds', v.skew));
        n := n + 1;
      end if;
    end loop;
  end loop;

  -- ١١ موقع وهمي / مشبوه (قدر المستطاع على الويب)
  for r in select * from alert_rules where season_id = p_season and is_active and type = 'mock_location' loop
    for v in select g.rep_id, rp.full_name, count(*) as cnt
               from gps_points g join reps rp on rp.id = g.rep_id
              where rp.season_id = p_season and g.recorded_at >= current_date and g.is_mock
              group by g.rep_id, rp.full_name loop
      if not exists (select 1 from alerts a where a.season_id = p_season and a.rep_id = v.rep_id
                      and a.type = 'mock_location' and a.created_at::date = current_date) then
        insert into alerts (season_id, rep_id, type, severity, title, payload)
        values (p_season, v.rep_id, 'mock_location', r.severity, 'نقاط موقع مشبوهة: ' || v.full_name,
                jsonb_build_object('points', v.cnt));
        n := n + 1;
      end if;
    end loop;
  end loop;

  -- ١٢ ارتفاع المرتجعات (الحد = عدد المرتجعات)
  for r in select * from alert_rules where season_id = p_season and is_active and type = 'high_returns' loop
    for v in select rt.rep_id, rp.full_name, count(*) as cnt
               from returns rt join reps rp on rp.id = rt.rep_id
              where rt.season_id = p_season and rt.recorded_at::date = current_date
              group by rt.rep_id, rp.full_name
             having count(*) >= greatest(r.threshold_minutes, 1) loop
      if not exists (select 1 from alerts a where a.season_id = p_season and a.rep_id = v.rep_id
                      and a.type = 'high_returns' and a.created_at::date = current_date) then
        insert into alerts (season_id, rep_id, type, severity, title, payload)
        values (p_season, v.rep_id, 'high_returns', r.severity, 'مرتجعات عالية: ' || v.full_name,
                jsonb_build_object('count', v.cnt));
        n := n + 1;
      end if;
    end loop;
  end loop;

  -- ١٣ عدد وجهات مخالف للحد المسموح
  for r in select * from alert_rules where season_id = p_season and is_active and type = 'destination_count_violation' loop
    for v in select t.rep_id, rp.full_name, rp.max_destinations, count(td.id) as cnt
               from trips t join reps rp on rp.id = t.rep_id
               join trip_destinations td on td.trip_id = t.id
              where t.season_id = p_season and t.work_date = current_date
                and rp.max_destinations is not null
              group by t.rep_id, rp.full_name, rp.max_destinations
             having count(td.id) > rp.max_destinations loop
      if not exists (select 1 from alerts a where a.season_id = p_season and a.rep_id = v.rep_id
                      and a.type = 'destination_count_violation' and a.created_at::date = current_date) then
        insert into alerts (season_id, rep_id, type, severity, title, payload)
        values (p_season, v.rep_id, 'destination_count_violation', r.severity, 'عدد وجهات أكبر من الحد: ' || v.full_name,
                jsonb_build_object('count', v.cnt, 'max', v.max_destinations));
        n := n + 1;
      end if;
    end loop;
  end loop;

  -- ١٤ دخول متزامن من أكثر من جهاز
  for r in select * from alert_rules where season_id = p_season and is_active and type = 'concurrent_login' loop
    for v in select rp.id as rep_id, rp.full_name, count(*) as cnt
               from user_sessions us join reps rp on rp.user_id = us.user_id
              where rp.season_id = p_season and us.revoked_at is null
                and us.last_seen_at > now() - interval '2 hours'
              group by rp.id, rp.full_name
             having count(*) > 1 loop
      if not exists (select 1 from alerts a where a.season_id = p_season and a.rep_id = v.rep_id
                      and a.type = 'concurrent_login' and a.created_at::date = current_date) then
        insert into alerts (season_id, rep_id, type, severity, title, payload)
        values (p_season, v.rep_id, 'concurrent_login', r.severity, 'دخول من أكثر من جهاز: ' || v.full_name,
                jsonb_build_object('sessions', v.cnt));
        n := n + 1;
      end if;
    end loop;
  end loop;

  -- ١٥ مزامنة متأخرة: رحلة مفتوحة ومفيش أي حدث وصل السيرفر من فترة
  for r in select * from alert_rules where season_id = p_season and is_active and type = 'no_sync' loop
    for v in select t.rep_id, rp.full_name, max(coalesce(te.sync_received_at, te.occurred_at)) as last_seen
               from trips t join reps rp on rp.id = t.rep_id
               join trip_events te on te.trip_id = t.id
              where t.season_id = p_season and t.work_date = current_date
                and t.status = 'open'
              group by t.rep_id, rp.full_name, t.id
             having max(coalesce(te.sync_received_at, te.occurred_at)) < now() - make_interval(mins => r.threshold_minutes) loop
      if not exists (select 1 from alerts a where a.season_id = p_season and a.rep_id = v.rep_id
                      and a.type = 'no_sync' and a.created_at::date = current_date) then
        insert into alerts (season_id, rep_id, type, severity, title, payload)
        values (p_season, v.rep_id, 'no_sync', r.severity, 'مزامنة متأخرة: ' || v.full_name,
                jsonb_build_object('last_seen', v.last_seen));
        n := n + 1;
      end if;
    end loop;
  end loop;

  return n;
end $$;

create or replace function public.eval_alerts(p_season uuid) returns int language sql as $$ select app.eval_alerts(p_season) $$;
grant execute on function public.eval_alerts(uuid) to authenticated;
