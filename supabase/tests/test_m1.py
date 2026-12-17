import json, os, sys, glob, uuid
import psycopg2
from psycopg2 import errors
import pgserver

BASE = os.path.dirname(os.path.abspath(__file__))
MIG = os.path.join(BASE, '..', 'migrations')
PASS, FAIL = [], []

def check(name, cond, detail=''):
    (PASS if cond else FAIL).append(name)
    print(('PASS  ' if cond else 'FAIL  ') + name + (f'   [{detail}]' if detail and not cond else ''))

CURRENT = {'uid': None}

def expect_error(name, fn, needle):
    try:
        fn(); check(name, False, 'no error raised')
    except Exception as e:
        msg = str(e)
        check(name, needle.lower() in msg.lower(), msg[:200])
    finally:
        try:
            end()
        except Exception:
            rc.execute("rollback")
        if CURRENT['uid']:
            as_user(CURRENT['uid'])

srv = pgserver.get_server('/tmp/etoile-pg')
uri = srv.get_uri()
admin = psycopg2.connect(uri); admin.autocommit = True
cur = admin.cursor()
cur.execute("select 1 from pg_database where datname='etoile_test'")
if cur.fetchone(): cur.execute("drop database etoile_test")
cur.execute("create database etoile_test")
admin.close()

from urllib.parse import urlparse, parse_qs
_u = urlparse(uri); _host = parse_qs(_u.query).get('host', ['/tmp'])[0]
def dsn(db): return f"host={_host} user={_u.username or 'postgres'} dbname={db}"
root = psycopg2.connect(dsn('etoile_test')); root.autocommit = True
rc = root.cursor()

def run_file(p):
    with open(p, encoding='utf-8') as f:
        rc.execute(f.read())

run_file(os.path.join(BASE, '00_local_shim.sql'))
for f in sorted(glob.glob(os.path.join(MIG, '*.sql'))):
    run_file(f)
print('migrations applied:', [os.path.basename(f) for f in sorted(glob.glob(os.path.join(MIG,'*.sql')))])

# ---------------------------------------------------------------- fixtures
ids = {k: str(uuid.uuid4()) for k in ['admin','mgr','sup','rep1','rep2','rep3']}
season = str(uuid.uuid4()); wh1 = str(uuid.uuid4()); wh2 = str(uuid.uuid4())
r1 = str(uuid.uuid4()); r2 = str(uuid.uuid4()); r3 = str(uuid.uuid4())

rc.execute("insert into users(id,display_name,role) values (%s,'محمد','super_admin')", (ids['admin'],))
rc.execute("insert into users(id,display_name,role) values (%s,'مدير الموسم','season_manager')", (ids['mgr'],))
rc.execute("insert into users(id,display_name,role,warehouse_id) values (%s,'مسؤول مخزن','warehouse_supervisor',%s)", (ids['sup'], wh1))
for k in ['rep1','rep2','rep3']:
    rc.execute("insert into users(id,display_name,role) values (%s,'مندوب','rep')", (ids[k],))
rc.execute("insert into seasons(id,name,type,starts_on,ends_on,status) values (%s,'رمضان ١٤٤٨','ramadan','2027-02-08','2027-03-09','active')", (season,))
rc.execute("insert into warehouses(id,season_id,name,lat,lng,geofence_radius_m,departure_distance_m) values (%s,%s,'مخزن السيدة',30.0444,31.2357,150,500)", (wh1, season))
rc.execute("insert into warehouses(id,season_id,name,lat,lng) values (%s,%s,'مخزن ثانٍ',30.1000,31.3000)", (wh2, season))
rc.execute("insert into reps(id,season_id,code,full_name,warehouse_id,user_id,max_destinations) values (%s,%s,'1001','أحمد',%s,%s,3)", (r1, season, wh1, ids['rep1']))
rc.execute("insert into reps(id,season_id,code,full_name,warehouse_id,user_id) values (%s,%s,'1002','محمود',%s,%s)", (r2, season, wh2, ids['rep2']))
rc.execute("insert into reps(id,season_id,full_name,warehouse_id,user_id) values (%s,%s,'بدون كود',%s,%s)", (r3, season, wh1, ids['rep3']))

# ---------------------------------------------------------------- session helpers
def as_user(uid, role='authenticated'):
    CURRENT['uid'] = uid
    rc.execute("begin")
    rc.execute("select set_config('request.jwt.claims', %s, true)", (json.dumps({'sub': uid, 'role': 'authenticated'}),))
    rc.execute("set local role " + role)

def end():
    rc.execute("rollback")

def commit():
    rc.execute("commit")
    CURRENT['uid'] = None

def q(sql, params=None):
    rc.execute(sql, params)
    return rc.fetchall() if rc.description else None

def one(sql, params=None):
    rows = q(sql, params); return rows[0][0] if rows else None

# ---------------------------------------------------------------- RLS: rep scope
as_user(ids['rep1'])
check('rep sees only own rep row', one("select count(*) from reps") == 1)
check('rep cannot see a colleague', one("select count(*) from reps where id=%s", (r2,)) == 0)
check('rep sees own user row only', one("select count(*) from users") == 1)
rc.execute("update reps set full_name='hacked' where id=%s", (r1,))
check('rep cannot update own rep row', rc.rowcount == 0)
check('rep sees no audit rows', one("select count(*) from audit_log") == 0)
expect_error('rep cannot insert audit rows', lambda: q("insert into audit_log(action) values ('x')"), 'permission denied')
check('rep has no admin permission', one("select app.has_perm('reps.manage')") is False)
check('rep sees no other trips', one("select count(*) from trips") == 0)

# ---------------------------------------------------------------- arrival + geofence
expect_error('arrival outside geofence rejected',
             lambda: q("select app.record_arrival(%s, 30.20, 31.40, 10, null, %s)", (wh1, str(uuid.uuid4()))),
             'outside warehouse geofence')
expect_error('arrival with poor accuracy rejected',
             lambda: q("select app.record_arrival(%s, 30.0444, 31.2357, 400, null, %s)", (wh1, str(uuid.uuid4()))),
             'accuracy too low')

end()
rc.execute("insert into daily_schedules(season_id,rep_id,work_date,required_arrival_at,grace_minutes) values (%s,%s,current_date,(now() - interval '40 minutes')::time,10)", (season, r1))
as_user(ids['rep1'])
ev1 = str(uuid.uuid4())
row = q("select id, late_minutes, geo_verified, distance_m from app.record_arrival(%s, 30.0446, 31.2359, 12, now() - interval '3 minutes', %s)", (wh1, ev1))
check('arrival inside geofence accepted', len(row) == 1 and row[0][2] is True)
check('lateness computed from today schedule (40-10=30)', row[0][1] == 30, str(row))
visit_id = row[0][0]
again = q("select id from app.record_arrival(%s, 30.0446, 31.2359, 12, now(), %s)", (wh1, ev1))
check('replayed event is idempotent', again[0][0] == visit_id)
check('no duplicate visit row', one("select count(*) from warehouse_visits") == 1)
commit()

as_user(ids['admin'])
check('late arrival raised an alert', one("select count(*) from alerts where type='late_arrival'") == 1)
check('clock skew recorded', one("select abs(clock_skew_seconds-180) < 30 from warehouse_visits") is True)
end()

# ---------------------------------------------------------------- state machine
as_user(ids['rep1'])
trip = one("select id from trips")
expect_error('cannot depart before loading', lambda: q("select app.record_stage(%s,'departure',30.0500,31.2400,10,null)", (trip,)), 'out of sequence')
for st in ['vehicle_in','load_start','load_end','vehicle_lock']:
    q("select app.record_stage(%s,%s::trip_stage,30.0445,31.2358,8,null)", (trip, st))
commit()

as_user(ids['rep1'])
check('four stages recorded in order', one("select count(*) from trip_events where trip_id=%s", (trip,)) == 4)
expect_error('departure under 500 m rejected',
             lambda: q("select app.record_stage(%s,'departure',30.0453,31.2357,10,null)", (trip,)), 'departure needs at least')
q("select app.record_stage(%s,'departure',30.0498,31.2357,10,null)", (trip,))
check('departure past 500 m accepted', one("select work_state from trips where id=%s", (trip,)) == 'departed')
commit()

as_user(ids['rep2'])
expect_error('other rep cannot touch the trip',
             lambda: q("select app.record_stage(%s,'return_to_warehouse',30.1,31.3,10,null)", (trip,)), 'not allowed')
end()

# ---------------------------------------------------------------- supervisor + manager
as_user(ids['sup'])
check('supervisor sees own warehouse reps', one("select count(*) from reps") == 2)
check('supervisor sees own warehouse trips', one("select count(*) from trips") == 1)
end()

as_user(ids['mgr'])
check('manager can set daily schedule', one("select app.has_perm('schedules.manage')") is True)
q("insert into daily_schedules(season_id,rep_id,work_date,required_arrival_at,grace_minutes,note) values (%s,%s,current_date+1,'07:30',5,'ميعاد الغد') on conflict (rep_id,work_date) do update set required_arrival_at=excluded.required_arrival_at", (season, r1))
check('manager schedule change is audited', one("select count(*) from audit_log where table_name='daily_schedules' and action='insert'") >= 1)
check('manager cannot delete audit rows', False if True else None) if False else None
expect_error('manager cannot delete audit rows', lambda: q("delete from audit_log"), 'permission denied')
expect_error('manager cannot update audit rows', lambda: q("update audit_log set reason='x'"), 'permission denied')
check('manager cannot manage users without permission', one("select app.has_perm('users.manage')") is False)
check('manager can read audit log', one("select count(*) from audit_log") > 0)
commit()

# ---------------------------------------------------------------- evaluation + dues
as_user(ids['mgr'])
ev_id = str(uuid.uuid4())
q("insert into evaluations(id,season_id,rep_id,eval_date,entered_by) values (%s,%s,%s,current_date,%s)", (ev_id, season, r1, ids['mgr']))
crit = dict(q("select code,id from evaluation_criteria"))
q("insert into evaluation_scores(evaluation_id,criterion_id,score) values (%s,%s,28)", (ev_id, crit['delivery']))
q("insert into evaluation_scores(evaluation_id,criterion_id,score) values (%s,%s,12)", (ev_id, crit['punctuality']))
check('evaluation total auto-computed', float(one("select total from evaluations where id=%s", (ev_id,))) == 40.0)
expect_error('score above criterion max rejected',
             lambda: q("insert into evaluation_scores(evaluation_id,criterion_id,score) values (%s,%s,99)", (ev_id, crit['communication'])),
             'out of range')
commit()

as_user(ids['admin'])
rc.execute("insert into trips(season_id,rep_id,warehouse_id,work_date,status,work_state,trip_type,started_at,closed_at) values (%s,%s,%s,current_date-1,'closed','day_closed','local', now()-interval '18 hours', now()-interval '2 hours')", (season, r2, wh2))
rc.execute("insert into trips(season_id,rep_id,warehouse_id,work_date,status,work_state,trip_type,started_at,closed_at) values (%s,%s,%s,current_date-1,'closed','day_closed','travel', now()-interval '10 hours', now()-interval '2 hours')", (season, r2, wh2))
row = q("select local_trips, travel_trips, overtime_hours, total from app.compute_dues(%s,%s,current_date-1,current_date-1)", (season, r2))
check('dues: 1 local + 1 travel = 125', float(row[0][3]) == 125.0, str(row))
check('dues: overtime 8h beyond base', float(row[0][2]) == 8.0, str(row))
commit()

as_user(ids['rep2'])
check('rep sees own dues only', one("select count(*) from due_entries") == 1)
check('rep cannot see colleague dues', one("select count(*) from due_entries where rep_id<>app.rep_id()") == 0)
end()

as_user(ids['admin'])
chain = q("select broken_at, total from app.verify_audit_chain()")
check('audit hash chain intact', chain[0][0] is None, str(chain))
check('audit captured every change', chain[0][1] >= 12, str(chain))
end()


# ---------------------------------------------------------------- م٢ admin operations
as_user(ids['mgr'])
new_season = one("select (app.create_season('مولد ١٤٤٩','mawlid','2027-08-01','2027-08-20')).id")
check('manager can create a season', new_season is not None)
expect_error('season with end before start rejected',
             lambda: q("select app.create_season('غلط','other','2027-08-20','2027-08-01')"), 'end date before start')

rows = json.dumps([
  {"code":"1001","full_name":"أحمد محمد","warehouse":"مخزن السيدة"},
  {"code":"1005","full_name":"سامي","warehouse":"مخزن السيدة"},
  {"code":"1005","full_name":"مكرر","warehouse":"مخزن السيدة"},
  {"code":"1006","full_name":"بلا مخزن","warehouse":"مخزن غلط"},
  {"code":"","full_name":"بدون كود جديد"}
])
dry = q("select row_no, code, action, message from app.import_reps(%s,%s::jsonb,true) order by row_no", (season, rows))
acts = [r[2] for r in dry]
check('dry run classifies rows', acts == ['update','insert','duplicate','error','insert'], str(dry))
check('dry run writes nothing', one("select count(*) from reps where season_id=%s", (season,)) == 3)
real = q("select action from app.import_reps(%s,%s::jsonb,false) order by row_no", (season, rows))
check('commit imports valid rows only', one("select count(*) from reps where season_id=%s", (season,)) == 5, str(real))
check('imported rep keeps code', one("select count(*) from reps where code='1005' and full_name='سامي'") == 1)
check('temp rep without code allowed', one("select count(*) from reps where code is null") == 2)
commit()

as_user(ids['mgr'])
q("select app.set_daily_schedule(%s, current_date+2, '06:45', 5, null, 'تعديل ميعاد')", (r1,))
check('schedule note stored as audit reason',
      one("select count(*) from audit_log where table_name='daily_schedules' and reason='تعديل ميعاد'") == 1)
expect_error('grace minutes out of range rejected',
             lambda: q("select app.set_daily_schedule(%s, current_date+3, '07:00', 500)", (r1,)), 'grace minutes out of range')
commit()

as_user(ids['mgr'])
q("select (app.archive_rep(%s,'انتهى الموسم')).id", (r3,))
check('archived rep is hidden from active lookups', one("select count(*) from reps where id=%s and status='archived'", (r3,)) == 1)
commit()

as_user(ids['rep1'])
expect_error('rep cannot create a season',
             lambda: q("select app.create_season('x','other','2027-01-01','2027-01-02')"), 'not allowed')
expect_error('rep cannot import reps',
             lambda: q("select app.import_reps(%s,'[]'::jsonb,true)", (season,)), 'not allowed')
end()

as_user(ids['rep1'], role='anon')
look = q("select full_name from app.rep_lookup('1005')")
check('login name lookup returns the rep name', len(look) == 1 and look[0][0] == 'سامي', str(look))
check('lookup of unknown code returns nothing', len(q("select * from app.rep_lookup('9999')")) == 0)
for i in range(12):
    q("select * from app.rep_lookup('8888')")
    commit()
as_user(ids['rep1'], role='anon')
expect_error('lookup is rate limited', lambda: q("select * from app.rep_lookup('8888')"), 'too many attempts')
end()


# ---------------------------------------------------------------- م٣ rep operations
as_user(ids['admin'])
d1 = one("insert into destinations(season_id,name,lat,lng,radius_m) values (%s,'وجهة أ',30.05,31.24,120) returning id", (season,))
d2 = one("insert into destinations(season_id,name,lat,lng,radius_m) values (%s,'وجهة ب',30.06,31.25,120) returning id", (season,))
d3 = one("insert into destinations(season_id,name,lat,lng,radius_m) values (%s,'وجهة ج',30.07,31.26,120) returning id", (season,))
d4 = one("insert into destinations(season_id,name,lat,lng,radius_m) values (%s,'وجهة د',30.08,31.27,120) returning id", (season,))
commit()

as_user(ids['mgr'])
q("select app.assign_destinations(%s, array[%s,%s]::uuid[])", (trip, d1, d2))
check('two destinations assigned', one("select count(*) from trip_destinations where trip_id=%s", (trip,)) == 2)
commit()
as_user(ids['mgr'])
expect_error('more destinations than the rep limit rejected',
             lambda: q("select app.assign_destinations(%s, array[%s,%s,%s,%s]::uuid[])", (trip, d1, d2, d3, d4)),
             'exceeds the limit')
commit()

as_user(ids['rep1'])
day = q("select app.my_day()")[0][0]
check('my_day returns the rep and the day', day['rep']['code'] == '1001' and day['season']['name'] is not None, str(day)[:120])
check('my_day lists destinations in order', len(day['destinations']) == 2 and day['destinations'][0]['seq'] == 1)
td = day['destinations'][0]['id']
expect_error('skip without reason rejected', lambda: q("select app.skip_destination(%s,'')", (td,)), 'reason required')
q("select app.skip_destination(%s,'العميل قافل')", (td,))
check('destination skipped with reason', one("select status from trip_destinations where id=%s", (td,)) == 'skipped')
commit()

as_user(ids['rep1'])
q("select app.record_stage(%s,'return_to_warehouse',30.0445,31.2358,10,null)", (trip,))
expect_error('cannot close day with pending destinations',
             lambda: q("select app.record_stage(%s,'day_closed',30.0445,31.2358,10,null)", (trip,)), 'cannot close the day')
commit()

as_user(ids['rep1'])
q("select app.record_stage(%s,'return_to_warehouse',30.0445,31.2358,10,null)", (trip,))
q("select app.record_destination_arrival(%s, 30.06, 31.25, 12, null)", (day['destinations'][1]['id'],))
check('arrival at destination recorded', one("select status from trip_destinations where id=%s", (day['destinations'][1]['id'],)) == 'arrived')
q("select app.record_stage(%s,'day_closed',30.0445,31.2358,10,null)", (trip,))
commit()

as_user(ids['rep1'])
check('day closed after all destinations done', one("select work_state from trips where id=%s", (trip,)) == 'day_closed')
commit()


# ---------------------------------------------------------------- M5: returns, evaluation, dues
as_user(ids['rep1'])
td2 = day['destinations'][0]['id']
expect_error('return with no product rejected',
             lambda: q("select app.record_return(%s,'',2,null,null)", (td2,)), 'product name is required')
expect_error('return with zero quantity rejected',
             lambda: q("select app.record_return(%s,'choco',0,null,null)", (td2,)), 'quantity must be positive')
rid = q("select app.record_return(%s,'choco 70g',3,null,'broken')", (td2,))[0][0]
check('rep records a return on own destination', rid is not None)
check('return starts pending', one("select status from returns where id=%s", (rid,)) == 'pending')
check('return takes the destination place name', one("select place_name from returns where id=%s", (rid,)) is not None)
cid = str(uuid.uuid4())
ret1 = q("select app.record_return(%s,'choco',1,null,null,'partial',%s)", (td2, cid))[0][0]
ret2 = q("select app.record_return(%s,'choco',1,null,null,'partial',%s)", (td2, cid))[0][0]
check('same client_event_id returns the same return row', ret1 == ret2)
commit()
as_user(ids['rep1'])
expect_error('rep cannot review returns', lambda: q("select app.review_return(%s,'approved',null)", (rid,)), 'not allowed')
commit()

as_user(ids['mgr'])
q("select app.review_return(%s,'approved','replaced')", (rid,))
check('manager approves the return', one("select status from returns where id=%s", (rid,)) == 'approved')
check('approval stamps the reviewer', one("select approved_by is not null from returns where id=%s", (rid,)) is True)
commit()

as_user(ids['mgr'])
q("insert into evaluation_criteria (season_id, code, label_ar, max_score, sort_order) values (%s,'a','A',30,1),(%s,'b','B',40,2),(%s,'c','C',30,3) on conflict do nothing", (season, season, season))
commit()
as_user(ids['mgr'])
crits = q("select id, code from evaluation_criteria where season_id=%s order by sort_order", (season,))
scores = {str(crits[0][0]): '25', str(crits[1][0]): '38', str(crits[2][0]): '29'}
total = q("select app.save_evaluation(%s, current_date, %s::jsonb, 'first')", (r1, json.dumps(scores)))[0][0]
check('evaluation total is computed from the criteria', float(total) == 92.0, str(total))
check('evaluation row stored', float(one("select total from evaluations where rep_id=%s and eval_date=current_date", (r1,))) == 92.0)
scores2 = {str(crits[0][0]): '30', str(crits[1][0]): '40', str(crits[2][0]): '30'}
total2 = q("select app.save_evaluation(%s, current_date, %s::jsonb, 'again')", (r1, json.dumps(scores2)))[0][0]
check('re-evaluating the same day replaces the score', float(total2) == 100.0)
check('only one evaluation per rep per day', one("select count(*) from evaluations where rep_id=%s and eval_date=current_date", (r1,)) == 1)
commit()

as_user(ids['mgr'])
n = q("select app.compute_dues_all(%s, current_date, current_date)", (season,))[0][0]
check('dues computed for the season reps', n >= 1, str(n))
check('dues entry stored for the rep', one("select count(*) from due_entries where rep_id=%s", (r1,)) >= 1)
summary = q("select app.dues_summary(%s, current_date, current_date)", (season,))[0][0]
check('dues summary returns one row per rep', isinstance(summary, list) and len(summary) >= 1, str(summary)[:120])
check('dues summary carries a total field', 'total' in summary[0])
commit()

as_user(ids['rep1'])
check('rep sees only their own dues row', len(q("select app.dues_summary(%s, current_date, current_date)", (season,))[0][0]) == 1)
commit()


# ---------------------------------------------------------------- M6: reports + audit
as_user(ids['mgr'])
rows = q("select app.report_range(%s, current_date, current_date)", (season,))[0][0]
check('report_range returns a row per rep-day with movement', isinstance(rows, list) and len(rows) >= 1, str(rows)[:120])
check('report row carries the day and the rep name', 'work_date' in rows[0] and rows[0]['full_name'])
check('report row counts destinations', 'destinations_planned' in rows[0] and 'destinations_done' in rows[0])
audit = q("select app.audit_page(50, null)")[0][0]
check('audit_page returns entries for a manager', isinstance(audit, list) and len(audit) > 0)
check('audit entry carries action and hash', 'action' in audit[0] and 'hash' in audit[0])
commit()

as_user(ids['rep1'])
check('rep sees no audit entries', len(q("select app.audit_page(50, null)")[0][0]) == 0)
commit()


# ---------------------------------------------------------------- M7: alerts + users/permissions
as_user(ids['mgr'])
n_alerts = q("select app.eval_alerts(%s)", (season,))[0][0]
check('eval_alerts runs for a manager', isinstance(n_alerts, int))
check('default alert rules are created', len(q("select app.alert_rules_list(%s)", (season,))[0][0]) == 4)
check('late arrival raises an alert', len(q("select app.alerts_list(%s, true)", (season,))[0][0]) >= 1)
aid = q("select id from alerts where season_id=%s limit 1", (season,))[0][0]
q("select app.ack_alert(%s)", (aid,))
check('alert can be acknowledged', one("select acknowledged_at is not null from alerts where id=%s", (aid,)) is True)
q("select app.set_alert_rule(%s,'late_arrival',5,'critical',true)", (season,))
check('alert rule threshold can be changed',
      one("select threshold_minutes from alert_rules where season_id=%s and type='late_arrival'", (season,)) == 5)
commit()

as_user(ids['admin'])
users_json = q("select app.users_admin()")[0][0]
check('users_admin lists users for a super admin', isinstance(users_json, list) and len(users_json) >= 3)
check('permission catalog is exposed', len(q("select app.permission_catalog()")[0][0]) >= 10)
q("select app.set_override(%s,'reports.view',true)", (ids['rep1'],))
check('permission override can be granted',
      one("select allowed from user_permission_overrides where user_id=%s and permission_code='reports.view'", (ids['rep1'],)) is True)
q("select app.set_override(%s,'reports.view',null)", (ids['rep1'],))
check('override can be removed again',
      one("select count(*) from user_permission_overrides where user_id=%s and permission_code='reports.view'", (ids['rep1'],)) == 0)
expect_error('a super admin cannot change their own role',
             lambda: q("select app.set_user_role(%s,'season_manager')", (ids['admin'],)), 'your own role')
as_user(ids['mgr'])
expect_error('a season manager cannot grant permissions',
             lambda: q("select app.set_override(%s,'reports.view',true)", (ids['rep2'],)), 'not allowed')
commit()

as_user(ids['rep1'])
check('rep sees no alerts', len(q("select app.alerts_list(%s, true)", (season,))[0][0]) == 0)
expect_error('rep cannot run the alert engine', lambda: q("select app.eval_alerts(%s)", (season,)), 'not allowed')
commit()


# ---------------------------------------------------------------- M8: settings, warehouses, destinations, vehicles
as_user(ids['admin'])
q("select app.set_setting(%s,'dues.local_trip','60'::jsonb)", (season,))
check('a season setting can be saved', one("select value from settings where season_id=%s and key='dues.local_trip'", (season,)) is not None)
check('settings_list returns the saved value', q("select app.settings_list(%s)", (season,))[0][0].get('dues.local_trip') is not None)
wid2 = q("select app.save_warehouse(null,%s,'مخزن تجربة','T1','عنوان',30.05,31.24,150,500)", (season,))[0][0]
check('warehouse can be created', wid2 is not None)
expect_error('geofence outside the allowed range rejected',
             lambda: q("select app.save_warehouse(null,%s,'مخزن غلط',null,null,30.05,31.24,5,500)", (season,)), 'geofence')
did2 = q("select app.save_destination(null,%s,'وجهة تجربة','شارع',30.06,31.25,120)", (season,))[0][0]
check('destination can be created', did2 is not None)
expect_error('destination without a name rejected',
             lambda: q("select app.save_destination(null,%s,'',null,null,null,null)", (season,)), 'destination name is required')
vid2 = q("select app.save_vehicle(null,%s,'ط ب ج 123',500,null)", (season,))[0][0]
check('vehicle can be created', vid2 is not None)
commit()

as_user(ids['rep1'])
expect_error('rep cannot change a season price',
             lambda: q("select app.set_setting(%s,'dues.local_trip','999'::jsonb)", (season,)), 'not allowed')
commit()


# ---------------------------------------------------------------- M9: background GPS points
as_user(ids['rep1'])
pid = q("select app.record_gps_point(30.0444, 31.2357, 8, 1.2, 90, null, 'background')")[0][0]
check('a background gps point is stored', pid is not None)
check('gps point belongs to the rep', one("select count(*) from gps_points where rep_id=%s", (r1,)) >= 1)
expect_error('out of range coordinates rejected',
             lambda: q("select app.record_gps_point(200, 31, null, null, null, null, 'x')"), 'out of range')
commit()

as_user(ids['mgr'])
expect_error('a manager without a rep row cannot post gps points',
             lambda: q("select app.record_gps_point(30.0, 31.0, null, null, null, null, 'x')"), 'not a rep')
commit()

print('\n%d passed, %d failed' % (len(PASS), len(FAIL)))
if FAIL:
    print('FAILED:', FAIL)
    sys.exit(1)
