-- ETOILE — 0019: إرسال التنبيهات على تليجرام.
-- ده الملف اللي اتنفذ فعليًا على المشروع savlbwvcllyiwtopyvce (اتسحب من الداتابيز نفسها).
-- التوكن في Vault باسم telegram_bot_token (ما بيتكتبش في الكود ولا في الريبو أبدًا).
-- الشات بيتسجل تلقائيًا من أول رسالة توصل للبوت (شوف 0020).

CREATE OR REPLACE FUNCTION app.telegram_config()
 RETURNS TABLE(token text, chat_id text)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'vault', 'pg_temp'
AS $function$
  select
    (select decrypted_secret from vault.decrypted_secrets where name = 'telegram_bot_token' limit 1),
    (select decrypted_secret from vault.decrypted_secrets where name = 'telegram_chat_id' limit 1) $function$


CREATE OR REPLACE FUNCTION app.notify_telegram()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'net', 'pg_temp'
AS $function$
declare v_token text; v_chat text; r record; n int := 0; body text;
begin
  select decrypted_secret into v_token from vault.decrypted_secrets where name = 'telegram_bot_token' limit 1;
  if v_token is null then return 0; end if;
  v_chat := app.telegram_chat();
  if v_chat is null then return 0; end if;

  for r in
    select a.id, a.severity, a.title, a.created_at, s.name as season_name
      from alerts a join seasons s on s.id = a.season_id
     where a.notified_at is null
     order by a.created_at
     limit 10
  loop
    body := format(E'%s: %s\nالموسم: %s\nالوقت: %s',
                   case r.severity when 'critical' then 'خطر' when 'warning' then 'تحذير' else 'معلومة' end,
                   r.title, r.season_name, to_char(r.created_at, 'YYYY-MM-DD HH24:MI'));

    perform net.http_post(
      url := 'https://api.telegram.org/bot' || v_token || '/sendMessage',
      headers := jsonb_build_object('Content-Type', 'application/json'),
      body := jsonb_build_object('chat_id', v_chat, 'text', body),
      timeout_milliseconds := 8000
    );

    update alerts set notified_at = now() where id = r.id;
    n := n + 1;
  end loop;
  return n;
end $function$


-- الجدولة: pg_cron + pg_net. لو الامتدادين مش موجودين، السطر ده بيتخطى بهدوء
-- والتنبيهات تفضل تتجمع لحد ما حد يشغّل الدالة يدويًا.
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('etoile-telegram', '*/5 * * * *', 'select app.notify_telegram()');
  end if;
exception when others then
  raise notice 'cron scheduling skipped: %', sqlerrm;
end $$;
