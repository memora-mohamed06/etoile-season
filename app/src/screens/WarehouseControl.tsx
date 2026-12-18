import { useEffect, useState } from 'react';
import { supabase } from '../supabase';
import { friendly } from '../errors';
import DateField from '../DateField';

type Row = {
  rep_id: string; full_name: string; rep_code: string | null; plate_no: string | null;
  arrived_at: string | null; late_minutes: number | null; geo_verified: boolean | null;
  trip_id: string | null; work_state: string;
  vehicle_in_at: string | null; load_start_at: string | null; load_end_at: string | null;
  locked_at: string | null; departed_at: string | null; returned_at: string | null;
  wait_minutes: number | null; load_minutes: number | null;
  waiting_now_minutes: number | null; loading_now_minutes: number | null;
  wait_flag: 'ok' | 'warn' | 'late'; load_flag: 'ok' | 'warn' | 'late';
  dest_done: number; dest_total: number;
};

type Warehouse = {
  id: string; name: string; code: string | null;
  reps_total: number; arrived: number; not_arrived: number; late: number;
  waiting_now: number; loading_now: number; loaded: number; departed: number;
  on_road: number; returned: number; late_wait: number; late_load: number;
  avg_wait_minutes: number | null; avg_load_minutes: number | null;
  max_wait_minutes: number | null; max_load_minutes: number | null;
  rows: Row[];
};

type Payload = {
  season_id: string; date: string;
  thresholds: { wait_alert_minutes: number; load_alert_minutes: number };
  warehouses: Warehouse[];
};

const STATE_AR: Record<string, string> = {
  not_started: 'لم يبدأ', arrived_warehouse: 'وصل المخزن', vehicle_in: 'داخل المخزن', loading: 'تحت التحميل',
  load_done: 'انتهى التحميل', locked: 'مقفولة', departed: 'غادر', en_route: 'في الطريق',
  at_destination: 'عند وجهة', all_destinations_done: 'أنهى الوجهات', back_at_warehouse: 'عاد', day_closed: 'انتهى يومه',
};

const FLAG_COLOR: Record<string, string> = { ok: 'inherit', warn: 'var(--amber)', late: 'var(--red)' };

function iso(d: Date) { return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`; }

function hhmm(isoStr: string | null): string {
  if (!isoStr) return '—';
  return new Date(isoStr).toLocaleTimeString('ar-EG', { hour: '2-digit', minute: '2-digit' });
}

function mins(v: number | null): string {
  if (v === null || v === undefined) return '—';
  if (v < 60) return `${v} د`;
  return `${Math.floor(v / 60)} س ${v % 60} د`;
}

export default function WarehouseControl({ version = 0, seasonId = null }: { version?: number; seasonId?: string | null }) {
  const [date, setDate] = useState(() => iso(new Date()));
  const [data, setData] = useState<Payload | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [open, setOpen] = useState<string | null>(null);

  async function load() {
    if (!supabase || !seasonId) { setData(null); return; }
    const { data: d, error } = await supabase.rpc('warehouse_control', { p_season: seasonId, p_date: date });
    if (error) { setError(friendly(error.message)); return; }
    setError(null);
    setData(d as Payload);
  }

  useEffect(() => { load(); }, [version, seasonId, date]);

  if (!seasonId) return <div className="et-card"><div className="et-empty">اختار موسم من فوق.</div></div>;
  if (error) return <div className="et-card"><div className="et-err">{error}</div></div>;
  if (!data) return <div className="et-empty">جارٍ التحميل…</div>;

  const totalCars = data.warehouses.reduce((a, w) => a + w.reps_total, 0);
  const totalLate = data.warehouses.reduce((a, w) => a + w.late, 0);
  const totalDeparted = data.warehouses.reduce((a, w) => a + w.departed, 0);

  return (
    <div>
      <div className="et-card" style={{ marginBottom: 12 }}>
        <div className="et-row" style={{ justifyContent: 'space-between' }}>
          <div>
            <h1 className="et-h1">مركز مراقبة المخازن</h1>
            <p className="et-sub">
              {totalCars} عربية · {totalDeparted} غادرت · {totalLate} متأخرين عن ميعاد الحضور
            </p>
          </div>
          <div style={{ maxWidth: 280 }}>
            <span className="et-label" style={{ margin: 0 }}>اليوم</span>
            <DateField value={date} onChange={setDate} />
          </div>
        </div>
        <div className="et-muted" style={{ marginTop: 8 }}>
          عتبات التأخير: انتظار أكثر من {data.thresholds.wait_alert_minutes} دقيقة، تحميل أكثر من {data.thresholds.load_alert_minutes} دقيقة
          (بتتعدل من الإعدادات).
        </div>
      </div>

      {data.warehouses.length === 0 && (
        <div className="et-card"><div className="et-empty">مفيش مخازن في الموسم ده. ضيف مخزن من الإعدادات.</div></div>
      )}

      {data.warehouses.map((w) => (
        <div key={w.id} className="et-card" style={{ marginBottom: 12 }}>
          <div className="et-row" style={{ justifyContent: 'space-between' }}>
            <b>{w.name}{w.code ? ` — ${w.code}` : ''}</b>
            <button className="et-btn-ghost" onClick={() => setOpen(open === w.id ? null : w.id)}>
              {open === w.id ? 'إخفاء التفاصيل' : 'التفاصيل'}
            </button>
          </div>

          <div className="et-grid" style={{ gridTemplateColumns: 'repeat(auto-fill,minmax(120px,1fr))', marginTop: 10 }}>
            <Stat label="سيارات" value={String(w.reps_total)} />
            <Stat label="وصلوا" value={String(w.arrived)} />
            <Stat label="لسه ما وصلوش" value={String(w.not_arrived)} />
            <Stat label="متأخرين" value={String(w.late)} tone={w.late > 0 ? 'late' : undefined} />
            <Stat label="مستنية" value={String(w.waiting_now)} tone={w.late_wait > 0 ? 'warn' : undefined} />
            <Stat label="تحت التحميل" value={String(w.loading_now)} tone={w.late_load > 0 ? 'late' : undefined} />
            <Stat label="غادرت" value={String(w.departed)} />
            <Stat label="في الطريق" value={String(w.on_road)} />
            <Stat label="متوسط الانتظار" value={mins(w.avg_wait_minutes)} />
            <Stat label="متوسط التحميل" value={mins(w.avg_load_minutes)} />
          </div>

          {open === w.id && (
            <div style={{ marginTop: 12, overflowX: 'auto' }}>
              {w.rows.length === 0 ? (
                <div className="et-empty">مفيش مناديب مرتبطين بالمخزن ده.</div>
              ) : (
                <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: 13, minWidth: 760 }}>
                  <thead>
                    <tr style={{ background: '#faf8f3', color: 'var(--muted)' }}>
                      {['المندوب', 'الكود', 'العربية', 'الوصول', 'دخول العربية', 'بداية التحميل', 'نهاية التحميل', 'القفل', 'المغادرة', 'مدة التحميل', 'الحالة'].map((h) => (
                        <th key={h} style={{ padding: '7px 6px', textAlign: 'right', borderBottom: '1px solid var(--line)', fontWeight: 500 }}>{h}</th>
                      ))}
                    </tr>
                  </thead>
                  <tbody>
                    {w.rows.map((r) => (
                      <tr key={r.rep_id} style={{ borderBottom: '1px solid var(--line)' }}>
                        <td style={{ padding: '7px 6px' }}>{r.full_name}</td>
                        <td style={{ padding: '7px 6px' }}>{r.rep_code ?? '—'}</td>
                        <td style={{ padding: '7px 6px' }}>{r.plate_no ?? '—'}</td>
                        <td style={{ padding: '7px 6px', color: (r.late_minutes ?? 0) > 0 ? 'var(--red)' : 'inherit' }}>
                          {hhmm(r.arrived_at)}{(r.late_minutes ?? 0) > 0 ? ` (+${r.late_minutes} د)` : ''}
                        </td>
                        <td style={{ padding: '7px 6px', color: FLAG_COLOR[r.wait_flag] }}>{hhmm(r.vehicle_in_at)}</td>
                        <td style={{ padding: '7px 6px' }}>{hhmm(r.load_start_at)}</td>
                        <td style={{ padding: '7px 6px' }}>{hhmm(r.load_end_at)}</td>
                        <td style={{ padding: '7px 6px' }}>{hhmm(r.locked_at)}</td>
                        <td style={{ padding: '7px 6px' }}>{hhmm(r.departed_at)}</td>
                        <td style={{ padding: '7px 6px', color: FLAG_COLOR[r.load_flag] }}>
                          {r.load_minutes !== null ? mins(r.load_minutes) : r.loading_now_minutes !== null ? `${mins(r.loading_now_minutes)} (شغال)` : '—'}
                        </td>
                        <td style={{ padding: '7px 6px' }}>
                          <span className="et-chip">{STATE_AR[r.work_state] ?? r.work_state}</span>
                          {r.dest_total > 0 ? <span className="et-muted"> {r.dest_done}/{r.dest_total}</span> : null}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              )}
              <div className="et-muted" style={{ marginTop: 8 }}>
                الأحمر معناه تجاوز العتبة، والأصفر قرب منها. الأوقات من سجل النظام مش من ساعة الموبايل.
              </div>
            </div>
          )}
        </div>
      ))}
    </div>
  );
}

function Stat({ label, value, tone }: { label: string; value: string; tone?: 'warn' | 'late' }) {
  const color = tone === 'late' ? 'var(--red)' : tone === 'warn' ? 'var(--amber)' : 'inherit';
  return (
    <div style={{ border: '1px solid var(--line)', borderRadius: 10, padding: '8px 10px' }}>
      <div className="et-muted" style={{ fontSize: 12 }}>{label}</div>
      <div style={{ fontFamily: "'Noto Kufi Arabic',sans-serif", fontSize: 17, color }}>{value}</div>
    </div>
  );
}
