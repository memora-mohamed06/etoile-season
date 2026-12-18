-- ETOILE — 0020: اكتشاف شات تليجرام + جدولة فحص التنبيهات.
-- نفس اللي اتنفذ على المشروع فعليًا: الدالة بتقرأ آخر التحديثات من البوت،
-- بتسجل chat_id في الإعدادات (settings) عشان الإرسال يعرف يبعت لمين.

CREATE OR REPLACE FUNCTION app.telegram_chat()
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'vault', 'net', 'pg_temp'
AS $function$
declare v_token text; v_chat text; v_req bigint; v_body text; v_status int; v_waited int := 0;
begin
  select decrypted_secret into v_chat from vault.decrypted_secrets where name = 'telegram_chat_id' limit 1;
  if v_chat is not null then return v_chat; end if;

  select decrypted_secret into v_token from vault.decrypted_secrets where name = 'telegram_bot_token' limit 1;
  if v_token is null then return null; end if;

  select net.http_get(url := 'https://api.telegram.org/bot' || v_token || '/getUpdates', timeout_milliseconds := 8000) into v_req;

  -- pg_net is asynchronous: give it a moment, then read the answer
  loop
    perform pg_sleep(0.5);
    v_waited := v_waited + 1;
    select status_code, content into v_status, v_body from net._http_response where id = v_req;
    exit when v_body is not null or v_waited >= 12;
  end loop;

  if v_body is null then return null; end if;
  begin
    select (u->'message'->'chat'->>'id') into v_chat
      from jsonb_array_elements((v_body::jsonb)->'result') u
     where u->'message'->'chat'->>'id' is not null
     limit 1;
  exception when others then return null;
  end;

  if v_chat is not null then
    begin
      perform vault.create_secret(v_chat, 'telegram_chat_id', 'chat id discovered from getUpdates');
    exception when unique_violation then
      perform vault.update_secret((select id from vault.secrets where name = 'telegram_chat_id'), v_chat, 'telegram_chat_id', 'chat id discovered from getUpdates');
    end;
  end if;
  return v_chat;
end $function$


do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('etoile-eval-alerts', '*/15 * * * *', 'select app.eval_alerts_all()');
  end if;
exception when others then
  raise notice 'cron scheduling skipped: %', sqlerrm;
end $$;
