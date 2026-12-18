import { useState } from 'react';
import { supabase } from '../supabase';
import { friendly } from '../errors';

// The assistant answers from a closed catalog of questions that run against the app's own data.
// No text and no numbers leave the app: the question is matched locally to one catalog entry,
// the entry runs an RPC the manager already has permission for, and the answer is built here.

type Answer = { title: string; lines: string[] };

type Entry = {
  id: string;
  keywords: string[];
  label: string;
  run: (seasonId: string, text: string) => Promise<Answer>;
};

const iso = (d: Date) => d.toISOString().slice(0, 10);

const ALERT_AR: Record<string, string> = {
  late_arrival: 'وصول متأخر', no_arrival: 'لم يسجل وصول', return_pending: 'مرتجعات منتظرة',
  long_stop: 'وقفة طويلة', late_vehicle_in: 'تأخر دخول العربية', late_loading: 'تأخر التحميل',
  departure_incomplete: 'مغادرة قبل استكمال الإجراءات', no_destination_arrival: 'وجهة اتأخرت',
  gps_lost: 'فقدان إشارة GPS', location_off: 'مفيش نقاط موقع', clock_skew: 'فرق ساعة الجهاز',
  mock_location: 'موقع مشبوه', high_returns: 'مرتجعات عالية', destination_count_violation: 'عدد وجهات أكبر من الحد',
  concurrent_login: 'دخول من أكثر من جهاز', no_sync: 'مزامنة متأخرة',
};

export default function Assistant({ seasonId = null }: { seasonId?: string | null }) {
  const [q, setQ] = useState('');
  const [answer, setAnswer] = useState<Answer | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  const CATALOG: Entry[] = [
    {
      id: 'today',
      keywords: ['النهاردة', 'اليوم', 'حالة', 'وصل', 'متأخر', 'لوحة'],
      label: 'حالة اليوم',
      run: async (s) => {
        const { data, error } = await supabase!.rpc('admin_today', { p_season: s });
        if (error) throw new Error(friendly(error.message));
        const d = data as Record<string, number>;
        return {
          title: 'حالة اليوم',
          lines: [
            `مناديب نشطين ${d.reps_total} · وصلوا ${d.arrived} · متأخرين ${d.late} · لسه ما وصلوش ${d.not_arrived}`,
            `داخل التحميل ${d.loading} · في الطريق ${d.on_road} · رجعوا ${d.back}`,
            `وجهات تمت ${d.destinations_done} من ${d.destinations_planned} · مرتجعات اليوم ${d.returns_today}`,
            `تنبيهات مفتوحة ${d.alerts_open}`,
          ],
        };
      },
    },
    {
      id: 'returns',
      keywords: ['مرتجع', 'مرتجعات', 'بضاعة راجعة'],
      label: 'المرتجعات المنتظرة',
      run: async (s) => {
        const { data, error } = await supabase!.from('returns')
          .select('product_name, quantity, place_name, status').eq('season_id', s).eq('status', 'pending');
        if (error) throw new Error(friendly(error.message));
        const rows = (data as { product_name: string; quantity: number; place_name: string | null }[]) ?? [];
        const qty = rows.reduce((a, r) => a + Number(r.quantity || 0), 0);
        return {
          title: 'المرتجعات المنتظرة',
          lines: rows.length === 0
            ? ['مفيش مرتجعات منتظرة مراجعة.']
            : [`${rows.length} مرتجع بإجمالي ${qty} قطعة.`,
               ...rows.slice(0, 6).map((r) => `• ${r.product_name} · ${Number(r.quantity)} · ${r.place_name ?? '—'}`)],
        };
      },
    },
    {
      id: 'late',
      keywords: ['تأخير', 'متأخرين', 'ميعاد', 'حضور'],
      label: 'التأخير آخر ٧ أيام',
      run: async (s) => {
        const to = new Date(); const from = new Date(); from.setDate(from.getDate() - 6);
        const { data, error } = await supabase!.rpc('report_range', { p_season: s, p_from: iso(from), p_to: iso(to) });
        if (error) throw new Error(friendly(error.message));
        const rows = ((data as { full_name: string; late_minutes: number | null; work_date: string }[]) ?? [])
          .filter((r) => (r.late_minutes ?? 0) > 0);
        return {
          title: 'التأخير آخر ٧ أيام',
          lines: rows.length === 0 ? ['مفيش تأخير مسجل في آخر ٧ أيام.']
            : [`${rows.length} حالة تأخير.`, ...rows.slice(0, 8).map((r) => `• ${r.full_name} · ${r.work_date} · ${r.late_minutes} دقيقة`)],
        };
      },
    },
    {
      id: 'dues',
      keywords: ['مستحق', 'مستحقات', 'فلوس', 'حساب'],
      label: 'المستحقات آخر ٧ أيام',
      run: async (s) => {
        const to = new Date(); const from = new Date(); from.setDate(from.getDate() - 6);
        const { data, error } = await supabase!.rpc('dues_summary', { p_season: s, p_from: iso(from), p_to: iso(to) });
        if (error) throw new Error(friendly(error.message));
        const rows = (data as { full_name: string; total: number; local_trips: number; travel_trips: number }[]) ?? [];
        const sum = rows.reduce((a, r) => a + Number(r.total || 0), 0);
        return {
          title: 'المستحقات آخر ٧ أيام',
          lines: rows.length === 0 ? ['مفيش مناديب في الموسم.']
            : [`الإجمالي ${sum}.`, ...rows.map((r) => `• ${r.full_name} · ${Number(r.total)} · ${r.local_trips} محلية و${r.travel_trips} سفر`)],
        };
      },
    },
    {
      id: 'evals',
      keywords: ['تقييم', 'درجات', 'درجة'],
      label: 'آخر التقييمات',
      run: async (s) => {
        const { data, error } = await supabase!.from('evaluations')
          .select('eval_date, total, reps(full_name)').eq('season_id', s)
          .order('eval_date', { ascending: false }).limit(6);
        if (error) throw new Error(friendly(error.message));
        const rows = (data as unknown as { eval_date: string; total: number; reps: { full_name: string } | null }[]) ?? [];
        return {
          title: 'آخر التقييمات',
          lines: rows.length === 0 ? ['مفيش تقييمات لسه.']
            : rows.map((r) => `• ${r.reps?.full_name ?? '—'} · ${r.eval_date} · ${Number(r.total)} من ١٠٠`),
        };
      },
    },
    {
      id: 'top_rep',
      keywords: ['أفضل', 'احسن', 'أحسن', 'الاول'],
      label: 'أفضل مندوب',
      run: async (s) => {
        const { data, error } = await supabase!.rpc('report_ranking', { p_season: s });
        if (error) throw new Error(friendly(error.message));
        const rows = (data as { rank: number; full_name: string; avg_evaluation: number | null; destinations_done: number; returns_qty: number }[]) ?? [];
        if (rows.length === 0) return { title: 'أفضل مندوب', lines: ['مفيش مناديب في الموسم ده.'] };
        const top = rows.slice(0, 5);
        return {
          title: 'أفضل مندوب',
          lines: [
            rows[0].avg_evaluation === null
              ? `${rows[0].full_name} في المقدمة، لكن لسه مفيش تقييمات مسجلة — الترتيب هنا بالوجهات المنجزة.`
              : `${rows[0].full_name} الأول بمتوسط تقييم ${rows[0].avg_evaluation} من ١٠٠.`,
            ...top.map((r) => `• ${r.rank}. ${r.full_name} · تقييم ${r.avg_evaluation ?? '—'} · وجهات ${r.destinations_done} · مرتجعات ${r.returns_qty}`),
          ],
        };
      },
    },
    {
      id: 'lowest_evals',
      keywords: ['أقل', 'اقل', 'الأقل', 'الاقل', 'أضعف'],
      label: 'الأقل تقييمًا',
      run: async (s) => {
        const { data, error } = await supabase!.rpc('report_ranking', { p_season: s });
        if (error) throw new Error(friendly(error.message));
        const rows = (data as { rank: number; full_name: string; avg_evaluation: number | null; returns_qty: number; late_days: number }[]) ?? [];
        const rated = rows.filter((r) => r.avg_evaluation !== null);
        if (rated.length === 0) return { title: 'الأقل تقييمًا', lines: ['مفيش تقييمات مسجلة لسه، فمفيش ترتيب.'] };
        const low = [...rated].sort((a, b) => Number(a.avg_evaluation) - Number(b.avg_evaluation)).slice(0, 5);
        return {
          title: 'الأقل تقييمًا',
          lines: low.map((r) => `• ${r.full_name} · تقييم ${r.avg_evaluation} · مرتجعات ${r.returns_qty} · أيام تأخير ${r.late_days}`),
        };
      },
    },
    {
      id: 'most_returns_rep',
      keywords: ['أكثر مندوب', 'اكتر مندوب', 'مرتجعات مندوب', 'أكثر مرتجعات'],
      label: 'أكثر مندوب مرتجعات',
      run: async (s) => {
        const { data, error } = await supabase!.rpc('report_season', { p_season: s });
        if (error) throw new Error(friendly(error.message));
        const rows = (data as { full_name: string; returns_qty: number; returns_count: number }[]) ?? [];
        const sorted = [...rows].sort((a, b) => Number(b.returns_qty) - Number(a.returns_qty)).filter((r) => Number(r.returns_qty) > 0);
        if (sorted.length === 0) return { title: 'أكثر مندوب مرتجعات', lines: ['مفيش مرتجعات مسجلة في الموسم ده.'] };
        return {
          title: 'أكثر مندوب مرتجعات',
          lines: sorted.slice(0, 6).map((r) => `• ${r.full_name} · ${Number(r.returns_qty)} قطعة في ${r.returns_count} مرتجع`),
        };
      },
    },
    {
      id: 'dest_returns',
      keywords: ['أكثر وجهة', 'اكتر وجهة', 'وجهة مرتجعات', 'وجهات مرتجعات'],
      label: 'أكثر وجهة مرتجعات',
      run: async (s) => {
        const to = new Date(); const from = new Date(); from.setDate(from.getDate() - 90);
        const { data, error } = await supabase!.rpc('report_returns', { p_season: s, p_from: iso(from), p_to: iso(to) });
        if (error) throw new Error(friendly(error.message));
        const rows = ((data as { by_destination?: { destination: string; count: number; quantity: number }[] }).by_destination) ?? [];
        if (rows.length === 0) return { title: 'أكثر وجهة مرتجعات', lines: ['مفيش مرتجعات مسجلة في آخر ٩٠ يوم.'] };
        return {
          title: 'أكثر وجهة مرتجعات',
          lines: rows.slice(0, 6).map((r) => `• ${r.destination} · ${Number(r.quantity)} قطعة في ${r.count} مرتجع`),
        };
      },
    },
    {
      id: 'avg_loading',
      keywords: ['تحميل', 'وقت التحميل', 'متوسط التحميل', 'انتظار'],
      label: 'متوسط وقت التحميل والانتظار',
      run: async (s) => {
        const to = new Date(); const from = new Date(); from.setDate(from.getDate() - 30);
        const { data, error } = await supabase!.rpc('report_warehouse', { p_season: s, p_from: iso(from), p_to: iso(to) });
        if (error) throw new Error(friendly(error.message));
        const rows = (data as { name: string; avg_wait_minutes: number | null; avg_load_minutes: number | null; arrivals: number }[]) ?? [];
        if (rows.length === 0) return { title: 'متوسط وقت التحميل', lines: ['مفيش مخازن في الموسم ده.'] };
        return {
          title: 'متوسط وقت التحميل والانتظار (آخر ٣٠ يوم)',
          lines: rows.map((r) => `• ${r.name} · انتظار ${r.avg_wait_minutes ?? '—'} د · تحميل ${r.avg_load_minutes ?? '—'} د · ${r.arrivals} وصول`),
        };
      },
    },
    {
      id: 'compare_seasons',
      keywords: ['مقارنة موسم', 'قارن موسم', 'مقارنة المواسم', 'موسمين'],
      label: 'مقارنة موسمين',
      run: async (s) => {
        const { data: seasons, error: e1 } = await supabase!.from('seasons').select('id, name').neq('id', s).limit(1);
        if (e1) throw new Error(friendly(e1.message));
        const other = ((seasons as { id: string; name: string }[]) ?? [])[0];
        if (!other) return { title: 'مقارنة مواسم', lines: ['مفيش موسم تاني للمقارنة لسه.'] };
        const { data, error } = await supabase!.rpc('report_compare', { p_season_a: s, p_season_b: other.id });
        if (error) throw new Error(friendly(error.message));
        const d = data as { a: Record<string, number | string>; b: Record<string, number | string> };
        const line = (label: string, k: string) => `${label}: ${d.a[k] ?? '—'} مقابل ${d.b[k] ?? '—'}`;
        return {
          title: `مقارنة ${d.a.name} و${d.b.name}`,
          lines: [
            line('مناديب', 'reps'), line('رحلات', 'trips'), line('وجهات تمت', 'destinations_done'),
            line('كمية مرتجعة', 'returns_qty'), line('مستحقات', 'dues_total'),
            line('متوسط التقييم', 'avg_evaluation'), line('متوسط انتظار المخزن (د)', 'avg_wait_minutes'),
            line('متوسط تحميل المخزن (د)', 'avg_load_minutes'),
          ],
        };
      },
    },
    {
      id: 'compare_reps',
      keywords: ['قارن', 'مقارنة مندوب', 'أداء'],
      label: 'مقارنة مندوبين',
      run: async (s, text) => {
        const { data: reps, error: e1 } = await supabase!.from('reps').select('id, full_name').eq('season_id', s);
        if (e1) throw new Error(friendly(e1.message));
        const list = (reps as { id: string; full_name: string }[]) ?? [];
        const named = list.filter((r) => text.includes(r.full_name));
        if (named.length < 2) {
          return { title: 'مقارنة مندوبين', lines: ['اكتب اسمين من مناديب الموسم في السؤال، مثال: قارن أداء أحمد سيد ومحمد علي.'] };
        }
        const { data, error } = await supabase!.rpc('report_season', { p_season: s });
        if (error) throw new Error(friendly(error.message));
        const rows = (data as { rep_id: string; full_name: string; trips: number; destinations_done: number; dues_total: number; avg_evaluation: number | null; returns_qty: number; late_days: number }[]) ?? [];
        const picked = named.slice(0, 2).map((n) => rows.find((r) => r.rep_id === n.id)).filter(Boolean) as typeof rows;
        return {
          title: `مقارنة ${picked.map((r) => r.full_name).join(' و')}`,
          lines: picked.map((r) => `• ${r.full_name} · رحلات ${r.trips} · وجهات ${r.destinations_done} · مستحقات ${r.dues_total} · تقييم ${r.avg_evaluation ?? '—'} · مرتجعات ${r.returns_qty} · تأخير ${r.late_days} يوم`),
        };
      },
    },
    {
      id: 'problems',
      keywords: ['مشاكل', 'مشكلات', 'مشكلة', 'متكرر'],
      label: 'المشكلات المتكررة',
      run: async (s) => {
        const { data, error } = await supabase!.from('alerts').select('type').eq('season_id', s);
        if (error) throw new Error(friendly(error.message));
        const rows = (data as { type: string }[]) ?? [];
        if (rows.length === 0) return { title: 'المشكلات المتكررة', lines: ['مفيش تنبيهات مسجلة في الموسم ده.'] };
        const counts = new Map<string, number>();
        for (const r of rows) counts.set(r.type, (counts.get(r.type) ?? 0) + 1);
        const top = [...counts.entries()].sort((a, b) => b[1] - a[1]).slice(0, 6);
        return { title: 'المشكلات المتكررة', lines: top.map(([t, c]) => `• ${ALERT_AR[t] ?? t} · ${c} تنبيه`) };
      },
    },
  ];

  async function ask() {
    const text = q.trim();
    if (!text) return;
    setError(null); setAnswer(null); setBusy(true);
    if (!seasonId) { setError('اختار موسم من فوق الأول.'); setBusy(false); return; }
    const hit = CATALOG.find((e) => e.keywords.some((k) => text.includes(k)));
    if (!hit) {
      setBusy(false);
      setError('مش فاهم السؤال ده. المساعد هنا بيجاوب من قائمة أسئلة محددة على بيانات التطبيق بس، ومش بيفهم أي كلام. جرّب واحدة من اللي تحت.');
      return;
    }
    try {
      setAnswer(await hit.run(seasonId, text));
    } catch (e) {
      setError(e instanceof Error ? e.message : String(e));
    }
    setBusy(false);
  }

  return (
    <div className="et-card">
      <h1 className="et-h1">المساعد</h1>
      <p className="et-sub">
        بيجاوب من بيانات التطبيق بس: السؤال بيتقري هنا في المتصفح، وبيتشغل استعلام جاهز من قائمة محددة، والإجابة بتتبني من الأرقام الراجعة.
        مفيش نص ولا رقم بيتبعت لأي خدمة خارجية، ومفيش ذكاء اصطناعي بيألّف أرقام.
      </p>

      <div className="et-row" style={{ gap: 8, marginTop: 10 }}>
        <input className="et-input" placeholder="اسأل: أفضل مندوب، أكثر مندوب مرتجعات، متوسط التحميل، قارن موسمين، المشكلات المتكررة"
               value={q} onChange={(e) => setQ(e.target.value)} onKeyDown={(e) => { if (e.key === 'Enter') ask(); }} />
        <button className="et-btn" disabled={busy} onClick={ask}>{busy ? '…' : 'اسأل'}</button>
      </div>

      <div className="et-row" style={{ gap: 6, marginTop: 8, flexWrap: 'wrap' }}>
        {CATALOG.map((e) => (
          <button key={e.id} className="et-chip" style={{ cursor: 'pointer' }} onClick={() => { setQ(e.label); }}>
            {e.label}
          </button>
        ))}
      </div>

      {error && <div className="et-err">{error}</div>}
      {answer && (
        <div className="et-note" style={{ marginTop: 12 }}>
          <b>{answer.title}</b>
          {answer.lines.map((l, i) => <div key={i} style={{ marginTop: 4 }}>{l}</div>)}
        </div>
      )}
    </div>
  );
}
