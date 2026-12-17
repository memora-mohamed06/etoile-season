import { useEffect, useState } from 'react';
import { supabase } from '../supabase';
import { friendly } from '../errors';

type Row = {
  rep_id: string; full_name: string; code: string | null; days: number;
  local_trips: number; travel_trips: number; overtime_hours: number;
  bonus: number; deduction: number; total: number;
};

function iso(d: Date) { return d.toISOString().slice(0, 10); }

export default function Dues({ version = 0, seasonId = null }: { version?: number; seasonId?: string | null }) {
  const [from, setFrom] = useState(() => { const d = new Date(); d.setDate(d.getDate() - 7); return iso(d); });
  const [to, setTo] = useState(() => iso(new Date()));
  const [rows, setRows] = useState<Row[]>([]);
  const [error, setError] = useState<string | null>(null);
  const [info, setInfo] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  async function load() {
    if (!supabase || !seasonId) { setRows([]); return; }
    const { data, error } = await supabase.rpc('dues_summary', { p_season: seasonId, p_from: from, p_to: to });
    if (error) { setError(friendly(error.message)); return; }
    setRows((data as Row[]) ?? []);
  }

  useEffect(() => { load(); }, [version, seasonId, from, to]);

  async function compute() {
    if (!supabase || !seasonId) return;
    setBusy(true); setError(null); setInfo(null);
    const { data, error } = await supabase.rpc('compute_dues_all', { p_season: seasonId, p_from: from, p_to: to });
    setBusy(false);
    if (error) { setError(friendly(error.message)); return; }
    setInfo(`اتحسبت المستحقات لـ ${data} مندوب على الفترة المحددة.`);
    await load();
  }

  const grand = rows.reduce((a, r) => a + Number(r.total || 0), 0);

  return (
    <div className="et-card">
      <div className="et-row" style={{ justifyContent: 'space-between' }}>
        <div>
          <h1 className="et-h1">المستحقات</h1>
          <p className="et-sub">بتتحسب من الرحلات وساعات العمل الإضافي على أسعار الموسم. الحساب بيتخزن، وتقدر تعيده في أي وقت.</p>
        </div>
        <span className="et-chip ok">الإجمالي {grand}</span>
      </div>

      <div className="et-row" style={{ gap: 8, marginTop: 8, flexWrap: 'wrap' }}>
        <label className="et-label" style={{ margin: 0 }}>من</label>
        <input className="et-input" type="date" value={from} onChange={(e) => setFrom(e.target.value)} style={{ maxWidth: 170 }} />
        <label className="et-label" style={{ margin: 0 }}>إلى</label>
        <input className="et-input" type="date" value={to} onChange={(e) => setTo(e.target.value)} style={{ maxWidth: 170 }} />
        <button className="et-btn" disabled={busy || !seasonId} onClick={compute}>
          {busy ? 'بيتحسب…' : 'احسب المستحقات'}
        </button>
      </div>

      {error && <div className="et-err">{error}</div>}
      {info && <div className="et-ok">{info}</div>}
      {!seasonId && <div className="et-empty">اختار موسم من فوق.</div>}

      {seasonId && (
        <div style={{ marginTop: 12, overflowX: 'auto' }}>
          <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: 14 }}>
            <thead>
              <tr style={{ textAlign: 'right', borderBottom: '1px solid var(--line)' }}>
                <th style={{ padding: 8 }}>المندوب</th>
                <th style={{ padding: 8 }}>أيام</th>
                <th style={{ padding: 8 }}>رحلات محلية</th>
                <th style={{ padding: 8 }}>رحلات سفر</th>
                <th style={{ padding: 8 }}>ساعات إضافي</th>
                <th style={{ padding: 8 }}>حافز</th>
                <th style={{ padding: 8 }}>خصم</th>
                <th style={{ padding: 8 }}>الإجمالي</th>
              </tr>
            </thead>
            <tbody>
              {rows.map((r) => (
                <tr key={r.rep_id} style={{ borderBottom: '1px solid var(--line)' }}>
                  <td style={{ padding: 8 }}>{r.full_name} <span className="et-muted">{r.code ?? ''}</span></td>
                  <td style={{ padding: 8 }}>{r.days}</td>
                  <td style={{ padding: 8 }}>{r.local_trips}</td>
                  <td style={{ padding: 8 }}>{r.travel_trips}</td>
                  <td style={{ padding: 8 }}>{Number(r.overtime_hours)}</td>
                  <td style={{ padding: 8 }}>{Number(r.bonus)}</td>
                  <td style={{ padding: 8 }}>{Number(r.deduction)}</td>
                  <td style={{ padding: 8 }}><b>{Number(r.total)}</b></td>
                </tr>
              ))}
              {rows.length === 0 && (
                <tr><td colSpan={8} className="et-empty" style={{ padding: 16 }}>مفيش مناديب في الموسم ده.</td></tr>
              )}
            </tbody>
          </table>
        </div>
      )}
    </div>
  );
}
