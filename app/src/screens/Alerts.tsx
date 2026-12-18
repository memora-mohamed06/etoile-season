import { useEffect, useState } from 'react';
import { supabase } from '../supabase';
import { friendly } from '../errors';

type Alert = {
  id: string; type: string; severity: string; title: string;
  payload: Record<string, unknown> | null; created_at: string;
  acknowledged_at: string | null; rep_name: string | null;
};
type Rule = { id: string; type: string; severity: string; threshold_minutes: number; is_active: boolean };

const TYPE_AR: Record<string, string> = {
  late_arrival: 'وصول متأخر',
  no_arrival: 'لم يسجل وصول',
  return_pending: 'مرتجعات منتظرة',
  long_stop: 'وقفة طويلة',
  late_vehicle_in: 'تأخر دخول العربية',
  late_loading: 'تأخر التحميل',
  departure_incomplete: 'مغادرة قبل استكمال الإجراءات',
  no_destination_arrival: 'وجهة اتأخرت',
  gps_lost: 'فقدان إشارة GPS',
  location_off: 'مفيش نقاط موقع',
  clock_skew: 'فرق ساعة الجهاز',
  mock_location: 'موقع مشبوه',
  high_returns: 'مرتجعات عالية',
  destination_count_violation: 'عدد وجهات أكبر من الحد',
  concurrent_login: 'دخول من أكثر من جهاز',
  no_sync: 'مزامنة متأخرة',
};
const SEV_AR: Record<string, string> = { info: 'معلومة', warning: 'تحذير', critical: 'خطر' };

export default function Alerts({ version = 0, seasonId = null }: { version?: number; seasonId?: string | null }) {
  const [rows, setRows] = useState<Alert[]>([]);
  const [rules, setRules] = useState<Rule[]>([]);
  const [openOnly, setOpenOnly] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [info, setInfo] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  async function load() {
    if (!supabase || !seasonId) { setRows([]); setRules([]); return; }
    const { data, error } = await supabase.rpc('alerts_list', { p_season: seasonId, p_open_only: openOnly });
    if (error) { setError(friendly(error.message)); return; }
    setRows((data as Alert[]) ?? []);
    const { data: r } = await supabase.rpc('alert_rules_list', { p_season: seasonId });
    setRules((r as Rule[]) ?? []);
  }

  useEffect(() => { load(); }, [version, seasonId, openOnly]);

  async function evaluate() {
    if (!supabase || !seasonId) return;
    setBusy(true); setError(null); setInfo(null);
    const { data, error } = await supabase.rpc('eval_alerts', { p_season: seasonId });
    setBusy(false);
    if (error) { setError(friendly(error.message)); return; }
    setInfo(`اتفحصت القواعد، وطلع ${data} تنبيه جديد.`);
    await load();
  }

  async function ack(id: string) {
    if (!supabase) return;
    const { error } = await supabase.rpc('ack_alert', { p_id: id });
    if (error) { setError(friendly(error.message)); return; }
    await load();
  }

  async function saveRule(r: Rule, patch: Partial<Rule>) {
    if (!supabase || !seasonId) return;
    const next = { ...r, ...patch };
    setError(null);
    const { error } = await supabase.rpc('set_alert_rule', {
      p_season: seasonId, p_type: next.type, p_threshold: Number(next.threshold_minutes),
      p_severity: next.severity, p_active: next.is_active,
    });
    if (error) { setError(friendly(error.message)); return; }
    await load();
  }

  return (
    <div className="et-grid">
      <div className="et-card">
        <div className="et-row" style={{ justifyContent: 'space-between' }}>
          <div>
            <h1 className="et-h1">التنبيهات</h1>
            <p className="et-sub">بتتولد من قواعد الموسم على بيانات اليوم نفسه. القاعدة اللي مش موجودة بتتضاف بالقيم الافتراضية أول فحص.</p>
          </div>
          <div className="et-row" style={{ gap: 8 }}>
            <button className="et-btn-ghost" onClick={() => setOpenOnly(!openOnly)}>
              {openOnly ? 'اعرض الكل' : 'اعرض المفتوح'}
            </button>
            <button className="et-btn" disabled={busy || !seasonId} onClick={evaluate}>
              {busy ? 'بيفحص…' : 'افحص دلوقتي'}
            </button>
          </div>
        </div>
        {error && <div className="et-err">{error}</div>}
        {info && <div className="et-ok">{info}</div>}
        {rows.length === 0 && <div className="et-empty">مفيش تنبيهات {openOnly ? 'مفتوحة' : ''}.</div>}
        {rows.map((a) => (
          <div key={a.id} className="et-row" style={{ justifyContent: 'space-between', padding: '9px 0', borderBottom: '1px solid var(--line)', flexWrap: 'wrap' }}>
            <div style={{ flex: '1 1 240px' }}>
              <div>{a.title}</div>
              <div className="et-muted">
                {TYPE_AR[a.type] ?? a.type} · {new Date(a.created_at).toLocaleString('ar-EG')}
                {a.acknowledged_at ? ' · اتقفل' : ''}
              </div>
            </div>
            <div className="et-row" style={{ gap: 6 }}>
              <span className={`et-chip ${a.severity === 'critical' ? 'warn' : a.severity === 'warning' ? '' : 'ok'}`}>
                {SEV_AR[a.severity] ?? a.severity}
              </span>
              {!a.acknowledged_at && <button className="et-btn-ghost" onClick={() => ack(a.id)}>تم</button>}
            </div>
          </div>
        ))}
      </div>

      <div className="et-card">
        <h2 className="et-h1" style={{ fontSize: 18 }}>قواعد التنبيه</h2>
        <p className="et-sub">المدة بالدقايق. «وصول متأخر» بيتقاس بعد ميعاد اليوم + السماح، و«لم يسجل وصول» بيستنى مهلة زيادة.</p>
        {rules.map((r) => (
          <div key={r.id} className="et-row" style={{ justifyContent: 'space-between', padding: '8px 0', borderBottom: '1px solid var(--line)', flexWrap: 'wrap' }}>
            <div style={{ flex: '1 1 150px' }}>{TYPE_AR[r.type] ?? r.type}</div>
            <div className="et-row" style={{ gap: 6 }}>
              <input className="et-input" type="number" min={0} style={{ maxWidth: 90 }} defaultValue={r.threshold_minutes}
                     onBlur={(e) => { if (Number(e.target.value) !== r.threshold_minutes) saveRule(r, { threshold_minutes: Number(e.target.value) }); }} />
              <select className="et-input" style={{ maxWidth: 120 }} value={r.severity}
                      onChange={(e) => saveRule(r, { severity: e.target.value })}>
                <option value="info">معلومة</option>
                <option value="warning">تحذير</option>
                <option value="critical">خطر</option>
              </select>
              <button className={`et-chip ${r.is_active ? 'ok' : 'warn'}`} style={{ cursor: 'pointer' }}
                      onClick={() => saveRule(r, { is_active: !r.is_active })}>
                {r.is_active ? 'مفعّلة' : 'مقفولة'}
              </button>
            </div>
          </div>
        ))}
        {rules.length === 0 && seasonId && <div className="et-empty">اضغط «افحص دلوقتي» مرة عشان تتضاف القواعد الافتراضية.</div>}
      </div>
    </div>
  );
}
