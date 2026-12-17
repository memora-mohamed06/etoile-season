-- ETOILE — 0016: أثر الإرسال الخارجي للتنبيهات.
-- الإرسال نفسه بيحصل في Edge Function اسمها telegram-alerts (supabase/functions/telegram-alerts).
-- الدالة بتقرأ التنبيهات المفتوحة اللي لسه ما اتبعتتش، وتبعت كل واحد على تليجرام، وتعلّم عليه notified_at.

alter table alerts add column if not exists notified_at timestamptz;
create index if not exists alerts_unnotified_idx on alerts (season_id, created_at) where notified_at is null;

comment on column alerts.notified_at is 'وقت إرسال التنبيه على القناة الخارجية (تليجرام). null يعني لسه ما اتبعتش.';
