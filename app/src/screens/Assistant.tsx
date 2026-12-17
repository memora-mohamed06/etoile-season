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
  run: (seasonId: string) => Promise<Answer>;
};

const iso = (d: Date) => d.toISOString().slice(0, 10);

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
      setAnswer(await hit.run(seasonId));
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
        <input className="et-input" placeholder="اسأل: حالة اليوم، المرتجعات المنتظرة، التأخير، المستحقات، التقييمات"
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
