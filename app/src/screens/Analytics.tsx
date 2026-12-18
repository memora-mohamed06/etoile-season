import { useEffect, useState } from 'react';
import { supabase } from '../supabase';
import { friendly } from '../errors';
import DateField from '../DateField';

type Row = Record<string, unknown>;
type Season = { id: string; name: string; status: string };

function iso(d: Date) { return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`; }

const TYPES = [
  { id: 'warehouses', label: 'المخازن', range: true },
  { id: 'trips', label: 'الرحلات', range: true },
  { id: 'destinations', label: 'الوجهات', range: true },
  { id: 'returns', label: 'المرتجعات', range: true },
  { id: 'attendance', label: 'الحضور والانصراف', range: true },
  { id: 'season', label: 'أداء الموسم', range: false },
  { id: 'ranking', label: 'الترتيب', range: false },
  { id: 'compare', label: 'مقارنة مواسم', range: false },
] as const;

type TypeId = (typeof TYPES)[number]['id'];

const COLS: Record<string, { key: string; label: string }[]> = {
  warehouses: [
    { key: 'name', label: 'المخزن' }, { key: 'reps', label: 'مناديب' }, { key: 'arrivals', label: 'وصول' },
    { key: 'late', label: 'متأخرين' }, { key: 'avg_wait_minutes', label: 'متوسط الانتظار (د)' },
    { key: 'avg_load_minutes', label: 'متوسط التحميل (د)' }, { key: 'departures', label: 'مغادرة' },
    { key: 'destinations_done', label: 'وجهات تمت' }, { key: 'destinations_planned', label: 'وجهات مخططة' },
    { key: 'returns_qty', label: 'كمية مرتجعة' },
  ],
  trips: [
    { key: 'work_date', label: 'اليوم' }, { key: 'full_name', label: 'المندوب' }, { key: 'code', label: 'الكود' },
    { key: 'warehouse', label: 'المخزن' }, { key: 'state', label: 'الحالة' },
    { key: 'departed_at', label: 'المغادرة' }, { key: 'returned_at', label: 'العودة' },
    { key: 'duration_minutes', label: 'المدة (د)' }, { key: 'destinations_done', label: 'وجهات تمت' },
    { key: 'destinations_total', label: 'إجمالي الوجهات' }, { key: 'returns_qty', label: 'كمية مرتجعة' },
  ],
  destinations: [
    { key: 'name', label: 'الوجهة' }, { key: 'address', label: 'العنوان' }, { key: 'planned', label: 'مرات التخطيط' },
    { key: 'arrived', label: 'وصول' }, { key: 'skipped', label: 'تم تخطيها' },
    { key: 'avg_delay_minutes', label: 'متوسط التأخير (د)' }, { key: 'returns_count', label: 'مرتجعات' },
    { key: 'returns_qty', label: 'كمية مرتجعة' },
  ],
  attendance: [
    { key: 'full_name', label: 'المندوب' }, { key: 'code', label: 'الكود' }, { key: 'days_scheduled', label: 'أيام مخططة' },
    { key: 'days_arrived', label: 'أيام حضور' }, { key: 'late_days', label: 'أيام تأخير' },
    { key: 'on_time_days', label: 'في الميعاد' }, { key: 'total_late_minutes', label: 'إجمالي التأخير (د)' },
    { key: 'avg_late_minutes', label: 'متوسط التأخير (د)' }, { key: 'avg_arrival', label: 'متوسط الوصول' },
    { key: 'avg_departure', label: 'متوسط المغادرة' },
  ],
  season: [
    { key: 'full_name', label: 'المندوب' }, { key: 'code', label: 'الكود' }, { key: 'days_arrived', label: 'أيام حضور' },
    { key: 'trips', label: 'رحلات' }, { key: 'destinations_done', label: 'وجهات تمت' },
    { key: 'destinations_total', label: 'إجمالي الوجهات' }, { key: 'hours_worked', label: 'ساعات' },
    { key: 'dues_total', label: 'مستحقات' }, { key: 'avg_evaluation', label: 'متوسط التقييم' },
    { key: 'returns_qty', label: 'كمية مرتجعة' }, { key: 'late_days', label: 'أيام تأخير' },
  ],
  ranking: [
    { key: 'rank', label: 'الترتيب' }, { key: 'full_name', label: 'المندوب' }, { key: 'code', label: 'الكود' },
    { key: 'avg_evaluation', label: 'متوسط التقييم' }, { key: 'evaluations', label: 'عدد التقييمات' },
    { key: 'destinations_done', label: 'وجهات تمت' }, { key: 'returns_qty', label: 'كمية مرتجعة' },
    { key: 'late_days', label: 'أيام تأخير' },
  ],
};

const STATE_AR: Record<string, string> = {
  not_started: 'لم يبدأ', arrived_warehouse: 'وصل المخزن', vehicle_in: 'داخل المخزن', loading: 'تحت التحميل',
  load_done: 'انتهى التحميل', locked: 'مقفولة', departed: 'غادر', en_route: 'في الطريق',
  at_destination: 'عند وجهة', all_destinations_done: 'أنهى الوجهات', back_at_warehouse: 'عاد', day_closed: 'انتهى يومه',
};

function show(v: unknown): string {
  if (v === null || v === undefined || v === '') return '—';
  if (typeof v === 'string' && /^\d{4}-\d{2}-\d{2}T/.test(v)) {
    return new Date(v).toLocaleTimeString('ar-EG', { hour: '2-digit', minute: '2-digit' });
  }
  return String(v);
}

export default function Analytics({ version = 0, seasonId = null }: { version?: number; seasonId?: string | null }) {
  const [type, setType] = useState<TypeId>('warehouses');
  const [from, setFrom] = useState(() => { const d = new Date(); d.setDate(d.getDate() - 7); return iso(d); });
  const [to, setTo] = useState(() => iso(new Date()));
  const [rows, setRows] = useState<Row[] | null>(null);
  const [returns, setReturns] = useState<Record<string, Row[]> | null>(null);
  const [compare, setCompare] = useState<Record<string, Row> | null>(null);
  const [seasons, setSeasons] = useState<Season[]>([]);
  const [seasonB, setSeasonB] = useState<string>('');
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    (async () => {
      if (!supabase) return;
      const { data } = await supabase.from('seasons').select('id, name, status').order('starts_on', { ascending: false });
      const list = (data as Season[]) ?? [];
      setSeasons(list);
      setSeasonB((cur) => cur || list.find((s) => s.id !== seasonId)?.id || '');
    })();
  }, [seasonId]);

  const meta = TYPES.find((t) => t.id === type)!;

  async function load() {
    if (!supabase || !seasonId) return;
    setBusy(true); setError(null); setRows(null); setReturns(null); setCompare(null);
    try {
      if (type === 'returns') {
        const { data, error } = await supabase.rpc('report_returns', { p_season: seasonId, p_from: from, p_to: to });
        if (error) { setError(friendly(error.message)); return; }
        setReturns(data as Record<string, Row[]>);
      } else if (type === 'compare') {
        if (!seasonB) { setError('اختار الموسم التاني للمقارنة.'); return; }
        const { data, error } = await supabase.rpc('report_compare', { p_season_a: seasonId, p_season_b: seasonB });
        if (error) { setError(friendly(error.message)); return; }
        setCompare(data as Record<string, Row>);
      } else {
        const rpc = { warehouses: 'report_warehouse', trips: 'report_trips', destinations: 'report_destinations', attendance: 'report_attendance', season: 'report_season', ranking: 'report_ranking' }[type];
        const args = meta.range ? { p_season: seasonId, p_from: from, p_to: to } : { p_season: seasonId };
        const { data, error } = await supabase.rpc(rpc, args);
        if (error) { setError(friendly(error.message)); return; }
        setRows((data as Row[]) ?? []);
      }
    } finally {
      setBusy(false);
    }
  }

  useEffect(() => { load(); }, [type, seasonId, from, to, seasonB, version]);

  function exportCsv() {
    let header: string[] = [];
    let body: string[][] = [];
    if (type === 'compare' && compare) {
      const a = compare.a as Row; const b = compare.b as Row;
      header = ['البند', String(a?.name ?? 'موسم ١'), String(b?.name ?? 'موسم ٢')];
      const keys: [string, string][] = [
        ['reps', 'مناديب'], ['trips', 'رحلات'], ['destinations_done', 'وجهات تمت'],
        ['returns_qty', 'كمية مرتجعة'], ['dues_total', 'مستحقات'], ['avg_evaluation', 'متوسط التقييم'],
        ['avg_wait_minutes', 'متوسط الانتظار (د)'], ['avg_load_minutes', 'متوسط التحميل (د)'],
      ];
      body = keys.map(([k, label]) => [label, show(a?.[k]), show(b?.[k])]);
    } else if (type === 'returns' && returns) {
      header = ['البند', 'العدد', 'الكمية'];
      const groups: [string, string][] = [['by_reason', 'سبب'], ['by_destination', 'وجهة'], ['by_day', 'يوم'], ['by_status', 'حالة']];
      body = groups.flatMap(([k, label]) => (returns[k] ?? []).map((r) => [
        `${label}: ${String(r.reason ?? r.destination ?? r.day ?? r.status ?? '')}`,
        show(r.count), show(r.quantity ?? ''),
      ]));
    } else {
      const cols = COLS[type] ?? [];
      header = cols.map((c) => c.label);
      body = (rows ?? []).map((r) => cols.map((c) => show(r[c.key])));
    }
    const csv = [header.join(','), ...body.map((b) => b.map((x) => `"${String(x).replace(/"/g, '""')}"`).join(','))].join('\n');
    const blob = new Blob(['\ufeff' + csv], { type: 'text/csv;charset=utf-8' });
    const a = document.createElement('a');
    a.href = URL.createObjectURL(blob);
    a.download = `تقرير-${meta.label}-${from}-${to}.csv`;
    a.click();
    URL.revokeObjectURL(a.href);
  }

  if (!seasonId) return <div className="et-card"><div className="et-empty">اختار موسم من فوق.</div></div>;

  return (
    <div>
      <div className="et-card" style={{ marginBottom: 12 }}>
        <h1 className="et-h1">التقارير والتحليلات</h1>
        <p className="et-sub">كل رقم هنا محسوب من سجلات النظام نفسها، ومفيش أي قيمة محفوظة مقدمًا.</p>

        <div className="et-row" style={{ gap: 6, marginTop: 12 }}>
          {TYPES.map((t) => (
            <button key={t.id} className="et-tab" aria-current={type === t.id} onClick={() => setType(t.id)}>{t.label}</button>
          ))}
        </div>

        <div className="et-row" style={{ gap: 12, marginTop: 12, alignItems: 'flex-end' }}>
          {meta.range && (
            <>
              <div style={{ flex: '1 1 220px' }}>
                <span className="et-label" style={{ margin: 0 }}>من</span>
                <DateField value={from} onChange={setFrom} />
              </div>
              <div style={{ flex: '1 1 220px' }}>
                <span className="et-label" style={{ margin: 0 }}>إلى</span>
                <DateField value={to} onChange={setTo} />
              </div>
            </>
          )}
          {type === 'compare' && (
            <div style={{ flex: '1 1 260px' }}>
              <span className="et-label" style={{ margin: 0 }}>الموسم التاني</span>
              <select className="et-input" value={seasonB} onChange={(e) => setSeasonB(e.target.value)}>
                <option value="">اختار موسم</option>
                {seasons.map((s) => <option key={s.id} value={s.id}>{s.name}</option>)}
              </select>
            </div>
          )}
          <button className="et-btn-ghost" onClick={load}>تحديث</button>
          <button className="et-btn-ghost" onClick={exportCsv}>تصدير CSV</button>
          <button className="et-btn-ghost" onClick={() => window.print()}>طباعة / PDF</button>
        </div>
      </div>

      {error && <div className="et-card"><div className="et-err">{error}</div></div>}
      {busy && <div className="et-empty">جارٍ الحساب…</div>}

      {!busy && type === 'compare' && compare && (
        <div className="et-card">
          <CompareTable a={compare.a as Row} b={compare.b as Row} />
        </div>
      )}

      {!busy && type === 'returns' && returns && (
        <div className="et-card">
          {(['by_reason', 'by_destination', 'by_day', 'by_status'] as const).map((g) => (
            <div key={g} style={{ marginBottom: 14 }}>
              <b>{g === 'by_reason' ? 'حسب السبب' : g === 'by_destination' ? 'حسب الوجهة' : g === 'by_day' ? 'حسب اليوم' : 'حسب الحالة'}</b>
              {(returns[g] ?? []).length === 0 ? (
                <div className="et-empty">مفيش بيانات في الفترة دي.</div>
              ) : (
                <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: 13, marginTop: 6 }}>
                  <tbody>
                    {(returns[g] ?? []).map((r, i) => (
                      <tr key={i} style={{ borderBottom: '1px solid var(--line)' }}>
                        <td style={{ padding: '6px 4px' }}>{String(r.reason ?? r.destination ?? r.day ?? r.status ?? '')}</td>
                        <td style={{ padding: '6px 4px', width: 90 }}>{show(r.count)}</td>
                        <td style={{ padding: '6px 4px', width: 90 }}>{r.quantity === undefined ? '' : show(r.quantity)}</td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              )}
            </div>
          ))}
        </div>
      )}

      {!busy && rows && type !== 'compare' && type !== 'returns' && (
        <div className="et-card" style={{ overflowX: 'auto' }}>
          {(COLS[type] ?? []).length === 0 || rows.length === 0 ? (
            <div className="et-empty">مفيش بيانات في الفترة دي. جرّب توسّع المدى أو غيّر الموسم.</div>
          ) : (
            <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: 13, minWidth: 720 }}>
              <thead>
                <tr style={{ background: '#faf8f3', color: 'var(--muted)' }}>
                  {(COLS[type] ?? []).map((c) => (
                    <th key={c.key} style={{ padding: '7px 6px', textAlign: 'right', borderBottom: '1px solid var(--line)', fontWeight: 500 }}>{c.label}</th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {rows.map((r, i) => (
                  <tr key={i} style={{ borderBottom: '1px solid var(--line)' }}>
                    {(COLS[type] ?? []).map((c) => (
                      <td key={c.key} style={{ padding: '7px 6px' }}>
                        {c.key === 'state' ? (STATE_AR[String(r[c.key])] ?? String(r[c.key] ?? '—')) : show(r[c.key])}
                      </td>
                    ))}
                  </tr>
                ))}
              </tbody>
            </table>
          )}
          {type === 'ranking' && rows.length > 0 && (
            <div className="et-muted" style={{ marginTop: 8 }}>
              الترتيب حسب متوسط التقييم. أعلى ١٠ = أول ١٠ صفوف، وأقل ١٠ = آخر ١٠ صفوف في نفس الجدول.
            </div>
          )}
        </div>
      )}

      <div className="et-note" style={{ marginTop: 12 }}>
        تصدير Excel بيطلع ملف CSV يفتح في Excel، وPDF بيطلع بالطباعة من المتصفح (دي الطريقة الوحيدة اللي بتطلع عربي سليم
        من غير خدمة مدفوعة).
      </div>
    </div>
  );
}

function CompareTable({ a, b }: { a: Row; b: Row }) {
  const rows: [string, string][] = [
    ['reps', 'مناديب'], ['trips', 'رحلات'], ['destinations_done', 'وجهات تمت'],
    ['returns_qty', 'كمية مرتجعة'], ['dues_total', 'مستحقات'], ['avg_evaluation', 'متوسط التقييم'],
    ['avg_wait_minutes', 'متوسط الانتظار (د)'], ['avg_load_minutes', 'متوسط التحميل (د)'],
  ];
  return (
    <table style={{ width: '100%', borderCollapse: 'collapse', fontSize: 14 }}>
      <thead>
        <tr style={{ background: '#faf8f3' }}>
          <th style={{ padding: 8, textAlign: 'right', borderBottom: '1px solid var(--line)' }}>البند</th>
          <th style={{ padding: 8, textAlign: 'right', borderBottom: '1px solid var(--line)' }}>{String(a?.name ?? 'الموسم الحالي')}</th>
          <th style={{ padding: 8, textAlign: 'right', borderBottom: '1px solid var(--line)' }}>{String(b?.name ?? 'الموسم التاني')}</th>
        </tr>
      </thead>
      <tbody>
        {rows.map(([k, label]) => (
          <tr key={k} style={{ borderBottom: '1px solid var(--line)' }}>
            <td style={{ padding: 8 }}>{label}</td>
            <td style={{ padding: 8 }}>{show(a?.[k])}</td>
            <td style={{ padding: 8 }}>{show(b?.[k])}</td>
          </tr>
        ))}
      </tbody>
    </table>
  );
}
