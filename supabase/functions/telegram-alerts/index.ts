// Sends the open alerts of the active season to a Telegram chat.
// Runs on a schedule (pg_cron -> net.http_post, or the Supabase scheduler).
// Secrets needed: TELEGRAM_BOT_TOKEN, TELEGRAM_CHAT_ID (set with `supabase secrets set`).
// SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are provided by the platform.

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const SEVERITY_AR: Record<string, string> = { info: 'معلومة', warning: 'تحذير', critical: 'خطر' };

Deno.serve(async () => {
  const url = Deno.env.get('SUPABASE_URL');
  const key = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  const token = Deno.env.get('TELEGRAM_BOT_TOKEN');
  const chat = Deno.env.get('TELEGRAM_CHAT_ID');
  if (!url || !key) return json({ error: 'missing supabase env' }, 500);
  if (!token || !chat) return json({ error: 'missing telegram secrets' }, 500);

  const db = createClient(url, key);

  const { data: seasons } = await db.from('seasons').select('id, name').eq('status', 'active').limit(1);
  const season = seasons?.[0];
  if (!season) return json({ sent: 0, reason: 'no active season' });

  const { data: alerts, error } = await db
    .from('alerts')
    .select('id, type, severity, title, payload, created_at, rep_id')
    .eq('season_id', season.id)
    .is('acknowledged_at', null)
    .is('notified_at', null)
    .order('created_at', { ascending: true })
    .limit(20);
  if (error) return json({ error: error.message }, 500);
  if (!alerts?.length) return json({ sent: 0 });

  let sent = 0;
  const ids: string[] = [];
  for (const a of alerts) {
    const lines = [
      `${SEVERITY_AR[a.severity] ?? a.severity}: ${a.title}`,
      `الموسم: ${season.name}`,
      `الوقت: ${new Date(a.created_at).toLocaleString('ar-EG')}`,
    ];
    const res = await fetch(`https://api.telegram.org/bot${token}/sendMessage`, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ chat_id: chat, text: lines.join('\n') }),
    });
    if (res.ok) { sent++; ids.push(a.id); }
  }
  if (ids.length) await db.from('alerts').update({ notified_at: new Date().toISOString() }).in('id', ids);
  return json({ sent, considered: alerts.length });
});

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { 'content-type': 'application/json' } });
}
