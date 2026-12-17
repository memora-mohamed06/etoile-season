import { useEffect, useState } from 'react';
import { supabase } from '../supabase';
import { friendly } from '../errors';
import DateField from '../DateField';

type Row = {
  work_date: string; rep_id: string; full_name: string; code: string | null;
  arrived_at: string | null; late_minutes: number | null; scheduled_at: string | null;
  destinations_planned: number; destinations_done: number;
  returns_count: number; returns_qty: number; due_total: number;
};

function iso(d: Date) { return d.toISOString().slice(0, 10); }

export default function Reports({ version = 0, seasonId = null }: { version?: number; seasonId?: string | null }) {
  const [from, setFrom] = useState(() => { const d = new Date(); d.setDate(d.getDate() - 7); return iso(d); });
  const [to, setTo] = useState(() => iso(new Date()));
  const [rows, setRows] = useState<Row[]>([]);
  const [error, setError] = useState<string | null>(null);
  const [repId, setRepId] = useState('');
  const [reps, setReps] = useState<{ id: string; full_name: string }[]>([]);

  async function load() {
    if (!supabase || !seasonId) { setRows([]); return; }
    const { data, error } = await supabase.rpc('report_range', { p_season: seasonId, p_from: from, p_to: to });
    if (error) { setError(friendly(error.message)); return; }
    setRows((data as Row[]) ?? []);
  }

  useEffect(() => { load(); }, [version, seasonId, from, to]);

  useEffect(() => {
    (async () => {
      if (!supabase || !seasonId) { setReps([]); return; }
      const { data } = await supabase.from('reps').select('id, full_name').eq('season_id', seasonId).order('code');
      setReps((data as { id: string; full_name: string }[]) ?? []);
    })();
  }, [seasonId]);

  const shown = repId ? rows.filter((r) => r.rep_id === repId) : rows;

  function exportCsv() {
    const head = ['اليوم', 'المندوب', 'الكود', 'ميعاد الحضور', 'وقت الوصول', 'تأخير (دقيقة)', 'وجهات مخططة', 'وجهات تمت', 'مرتجعات', 'كمية مرتجعة', 'مستحقات'];
    const lines = [head.join(',')].concat((repId ? rows.filter((r) => r.rep_id === repId) : rows).map((r) => [
      r.work_date, r.full_name, r.code ?? '',
      r.scheduled_at ? r.scheduled_at.slice(0, 5) : '',
      r.arrived_at ? new Date(r.arrived_at).toLocaleTimeString('ar-EG') : '',
      r.late_minutes ?? 0, r.destinations_planned, r.destinations_done,
      r.returns_count, r.returns_qty, r.due_total,
    ].join(',')));
    const blob = new Blob(['\ufeff' + lines.join('\n')], { type: 'text/csv;charset=utf-8' });
    const a = document.createElement('a');
    a.href = URL.createObjectURL(blob);
    a.download = `تقرير-${from}-${to}.csv`;
    a.click();
    URL.revokeObjectURL(a.href);
  }

  const totals = (repId ? rows.filter((r) => r.rep_id === repId) : rows).reduce((a, r) => ({
    late: a.late + (r.late_minutes ?? 0),
    done: a.done + Number(r.destinations_done || 0),
    ret: a.ret + Number(r.returns_count || 0),
    due: a.due + Number(r.due_total || 0),
  }), { late: 0, done: 0, ret: 0, due: 0 });

  return (
    <div className="et-card">
      <div className="et-row" style={{ justifyContent: 'space-between' }}>
        <div>
          <h1 className="et-h1">التقارير</h1>
          <p className="et-sub">يوم بيوم لكل مندوب: الحضور والتأخير والوجهات والمرتجعات والمستحقات. تقدر تنزّلها CSV وتفتحها على Excel.</p>
        </div>
        <button className="et-btn-ghost" onClick={exportCsv} disabled={!rows.length}>نزّل CSV</button>
      </div>

      <div className="et-row" style={{ gap: 8, marginTop: 8, flexWrap: 'wrap' }}>
        <label className="et-label" style={{ margin: 0 }}>من</label>
        <DateField value={from} onChange={setFrom} />
        <label className="et-label" style={{ margin: 0 }}>إلى</label>
        <DateField value={to} onChange={setTo} />
        <select className="et-input" style={{ maxWidth: 190 }} value={repId} onChange={(e) => setRepId(e.target.value)}>
          <option value="">كل المناديب</option>
          {reps.map((r) => <option key={r.id} value={r.id}>{r.full_name}</option>)}
        </select>
        <span className="et-chip">تأخير {totals.late} د</span>
        <span className="et-chip ok">وجهات {totals.done}</span>
        <span className="et-chip warn">مرتجعات {totals.ret}</span>
        <span className="et-chip">مستحقات {totals.due}</span>
      </div>

      {error && <div className="et-err">{error}</div>}
      {!seasonId && <div className="et-empty">اختار موسم من فوق.</div>}

      {seasonId && (
        <div style={{ marginTop: 12, overflowX: 'auto' }}>
          <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: 13 }}>
            <thead>
              <tr style={{ textAlign: 'right', borderBottom: '1px solid var(--line)' }}>
                <th style={{ padding: 6 }}>اليوم</th>
                <th style={{ padding: 6 }}>المندوب</th>
                <th style={{ padding: 6 }}>ميعاد</th>
                <th style={{ padding: 6 }}>وصول</th>
                <th style={{ padding: 6 }}>تأخير</th>
                <th style={{ padding: 6 }}>وجهات</th>
                <th style={{ padding: 6 }}>مرتجعات</th>
                <th style={{ padding: 6 }}>مستحقات</th>
              </tr>
            </thead>
            <tbody>
              {shown.map((r, i) => (
                <tr key={i} style={{ borderBottom: '1px solid var(--line)' }}>
                  <td style={{ padding: 6 }}>{r.work_date}</td>
                  <td style={{ padding: 6 }}>{r.full_name}</td>
                  <td style={{ padding: 6 }}>{r.scheduled_at ? r.scheduled_at.slice(0, 5) : '—'}</td>
                  <td style={{ padding: 6 }}>{r.arrived_at ? new Date(r.arrived_at).toLocaleTimeString('ar-EG', { hour: '2-digit', minute: '2-digit' }) : '—'}</td>
                  <td style={{ padding: 6 }}>{r.late_minutes ? `${r.late_minutes} د` : '—'}</td>
                  <td style={{ padding: 6 }}>{r.destinations_done}/{r.destinations_planned}</td>
                  <td style={{ padding: 6 }}>{r.returns_count}</td>
                  <td style={{ padding: 6 }}>{Number(r.due_total)}</td>
                </tr>
              ))}
              {shown.length === 0 && <tr><td colSpan={8} className="et-empty" style={{ padding: 16 }}>مفيش حركة في الفترة دي.</td></tr>}
            </tbody>
          </table>
        </div>
      )}
    </div>
  );
}
