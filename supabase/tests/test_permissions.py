"""اختبار تجاوز الصلاحيات على الداتابيز الحقيقية.
كل فحص بيدخل بصفة مستخدم حقيقي (JWT محاكى) وبتحاول يعمل حاجة مش من حقه، والنتيجة المتوقعة رفض.
التشغيل: python3 supabase/tests/test_permissions.py
"""
import json, sys
import psycopg2

PW = open('/tmp/dbpass').read().strip()
HOST = "aws-0-eu-central-1.pooler.supabase.com"
USER = "postgres.savlbwvcllyiwtopyvce"

passed = failed = 0

def check(name, ok, detail=""):
    global passed, failed
    if ok:
        passed += 1
        print(f"PASS  {name}")
    else:
        failed += 1
        print(f"FAIL  {name} {detail}")

def main():
    c = psycopg2.connect(host=HOST, port=5432, user=USER, password=PW, dbname="postgres", connect_timeout=15, sslmode="require")
    c.autocommit = False
    cur = c.cursor()

    cur.execute("select id from users where role='rep' limit 1")
    rep_user = cur.fetchone()[0]
    cur.execute("select id, season_id from reps where user_id=%s", (rep_user,))
    rep_id, season = cur.fetchone()
    cur.execute("select id from users where role='super_admin' limit 1")
    admin = cur.fetchone()[0]
    cur.execute("select id from seasons where status='active' limit 1")
    active = cur.fetchone()[0]
    cur.execute("select count(*) from reps where season_id=%s", (season,))
    reps_in_season = cur.fetchone()[0]
    c.commit()

    def as_role(uid, sql, params=None):
        """ينفذ استعلام بصفة مستخدم ويرجع (نجح, نتيجة أو رسالة الخطأ)"""
        try:
            cur.execute("set local role authenticated")
            cur.execute("select set_config('request.jwt.claims', %s, true)",
                        (json.dumps({"sub": str(uid), "role": "authenticated"}),))
            cur.execute(sql, params)
            rows = cur.fetchall()
            c.rollback()
            return True, rows
        except Exception as e:
            c.rollback()
            return False, str(e).splitlines()[0]

    def as_anon(sql, params=None):
        try:
            cur.execute("set local role anon")
            cur.execute("select set_config('request.jwt.claims', '', true)")
            cur.execute(sql, params)
            rows = cur.fetchall()
            c.rollback()
            return True, rows
        except Exception as e:
            c.rollback()
            return False, str(e).splitlines()[0]

    # ---- المندوب
    ok, rows = as_role(rep_user, "select id from reps")
    check("المندوب يرى صفّه فقط", ok and len(rows) == 1 and str(rows[0][0]) == str(rep_id), f"rows={len(rows) if ok else rows}")

    ok, rows = as_role(rep_user, "select id from trips where rep_id <> %s", (rep_id,))
    check("المندوب لا يرى رحلات غيره", ok and len(rows) == 0)

    ok, rows = as_role(rep_user, "select * from audit_log limit 5")
    check("المندوب لا يقرأ سجل التدقيق", (not ok) or len(rows) == 0)

    ok, rows = as_role(rep_user, "update reps set full_name='تعديل' where id=%s", (rep_id,))
    check("المندوب لا يعدّل بياناته", (not ok) or rows == [])

    ok, res = as_role(rep_user, "select public.admin_today()")
    check("المندوب لا ينادي لوحة اليوم", not ok, str(res)[:60])

    ok, res = as_role(rep_user, "select public.live_map(%s)", (active,))
    check("المندوب لا ينادي خريطة المدير", not ok, str(res)[:60])

    ok, res = as_role(rep_user, "select public.warehouse_control(%s, current_date)", (active,))
    check("المندوب لا ينادي مركز المخازن", not ok, str(res)[:60])

    ok, res = as_role(rep_user, "select public.report_season(%s)", (active,))
    check("المندوب لا ينادي تقارير الموسم", not ok, str(res)[:60])

    ok, res = as_role(rep_user, "select public.eval_alerts(%s)", (active,))
    check("المندوب لا يشغّل محرك التنبيهات", not ok, str(res)[:60])

    ok, rows = as_role(rep_user, "insert into alerts (season_id, type, severity, title) values (%s,'x','info','x') returning id", (active,))
    check("المندوب لا يزوّر تنبيه", (not ok) or rows == [])

    ok, rows = as_role(rep_user, "select id from users")
    check("المندوب لا يقرأ المستخدمين", ok and len(rows) <= 1)

    # ---- الزائر بدون تسجيل
    ok, rows = as_anon("select id from reps")
    check("بدون تسجيل: مفيش أي صف من المناديب", (not ok) or len(rows) == 0)

    ok, rows = as_anon("select id from seasons")
    check("بدون تسجيل: مفيش مواسم", (not ok) or len(rows) == 0)

    # ---- المدير
    ok, rows = as_role(admin, "select id from reps where season_id=%s", (season,))
    check("المدير يرى كل مناديب الموسم", ok and len(rows) == reps_in_season, f"rows={len(rows) if ok else rows}")

    ok, res = as_role(admin, "select public.live_map(%s)", (active,))
    check("المدير ينادي الخريطة", ok and res and res[0][0] is not None, str(res)[:60])

    ok, res = as_role(admin, "delete from audit_log where id is not null")
    check("حتى المدير لا يحذف سجل التدقيق", (not ok) or res == [])

    ok, res = as_role(admin, "update audit_log set action='x'")
    check("حتى المدير لا يعدّل سجل التدقيق", (not ok) or res == [])

    print(f"\n{passed} ناجح، {failed} فاشل")
    return 0 if failed == 0 else 1

if __name__ == '__main__':
    sys.exit(main())
