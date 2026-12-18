import json, os, sys, glob
import pgserver, psycopg2

DATA='/tmp/dump'
d = pgserver.get_server('/tmp/pgdrill')
uri = d.get_uri()
print("server:", uri.split('@')[-1] if '@' in uri else uri)
conn = psycopg2.connect(uri); conn.autocommit = True
cur = conn.cursor()
cur.execute("select version()"); print("version:", cur.fetchone()[0][:40])

# 1) شيم محلي: الأدوار وسكيما auth زي سوبابيز
cur.execute("""
do $$ begin
  if not exists (select 1 from pg_roles where rolname='anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname='authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_roles where rolname='service_role') then create role service_role nologin; end if;
end $$;
create schema if not exists auth;
create table if not exists auth.users (id uuid primary key, email text, encrypted_password text,
  email_confirmed_at timestamptz, raw_user_meta_data jsonb, created_at timestamptz default now());
create or replace function auth.uid() returns uuid language sql stable as $$
  select nullif(current_setting('request.jwt.claims', true)::jsonb ->> 'sub','')::uuid $$;
create or replace function auth.role() returns text language sql stable as $$
  select coalesce(current_setting('request.jwt.claims', true)::jsonb ->> 'role','authenticated') $$;
""")
print("shim ok")
# بدائل الامتدادات اللي سوبابيز بيوفّرها (vault / pg_net / pg_cron) — للاختبار المحلي فقط
cur.execute("""
create schema if not exists vault;
create table if not exists vault.decrypted_secrets (id uuid default gen_random_uuid(), name text, decrypted_secret text);
create schema if not exists net;
create or replace function net.http_post(url text, headers jsonb default '{}'::jsonb, body jsonb default '{}'::jsonb, timeout_milliseconds int default 5000) returns bigint language sql as $fn$ select 1::bigint $fn$;
create or replace function net.http_get(url text, headers jsonb default '{}'::jsonb, timeout_milliseconds int default 5000) returns bigint language sql as $fn$ select 1::bigint $fn$;
create table if not exists net._http_response (id bigint primary key, status_code int, content text, timed_out boolean, error_msg text);
create schema if not exists cron;
create table if not exists cron.job (jobid bigserial primary key, jobname text, schedule text, command text);
create or replace function cron.schedule(p_name text, p_sched text, p_cmd text) returns bigint language sql as $fn$ insert into cron.job(jobname, schedule, command) values (p_name, p_sched, p_cmd) returning jobid $fn$;
""")
print("extensions stub ok")


# 2) الترحيلات بالترتيب
migs = sorted(glob.glob('supabase/migrations/*.sql'))
for m in migs:
    sql = open(m, encoding='utf-8').read()
    try:
        cur.execute(sql)
        print("MIG OK  ", os.path.basename(m))
    except Exception as e:
        print("MIG FAIL", os.path.basename(m), "|", str(e).splitlines()[0])
        conn.close(); sys.exit(1)

# 3) استعادة البيانات من النسخة
manifest = json.load(open(f'{DATA}/manifest.json'))
cur.execute("set session_replication_role = replica")
tables = [t for t in manifest if os.path.exists(f'{DATA}/{t}.csv')]
cur.execute("truncate table " + ", ".join(f'public."{t}"' for t in tables) + " cascade")
for t in sorted(tables, key=lambda x: manifest[x]):
    with open(f'{DATA}/{t}.csv', encoding='utf-8') as f:
        cur.copy_expert(f'copy public."{t}" from stdin with (format csv, header true)', f)
cur.execute("set session_replication_role = origin")
print("data restored:", len(tables), "tables")

# 4) التحقق: كل جدول فيه نفس عدد الصفوف
bad = []
for t, n in manifest.items():
    cur.execute(f'select count(*) from public."{t}"')
    got = cur.fetchone()[0]
    if got != n: bad.append((t, n, got))
print("row counts match:", "YES" if not bad else f"NO {bad}")

cur.execute("select count(*) from information_schema.tables where table_schema='public' and table_type='BASE TABLE'")
print("tables:", cur.fetchone()[0])
cur.execute("select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public'")
print("public functions:", cur.fetchone()[0])
cur.execute("select count(*) from pg_policies where schemaname='public'")
print("RLS policies:", cur.fetchone()[0])
conn.close()
