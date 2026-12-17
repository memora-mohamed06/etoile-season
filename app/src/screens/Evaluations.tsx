import { useEffect, useState } from 'react';
import { supabase } from '../supabase';
import { friendly } from '../errors';

type Crit = { id: string; code: string; label_ar: string; max_score: number; sort_order: number };
type Rep = { id: string; full_name: string; code: string | null };
type EvalRow = { id: string; rep_id: string; eval_date: string; total: number; note: string | null };

export default function Evaluations({ version = 0, seasonId = null }: { version?: number; seasonId?: string | null }) {
  const [criteria, setCriteria] = useState<Crit[]>([]);
  const [reps, setReps] = useState<Rep[]>([]);
  const [evals, setEvals] = useState<EvalRow[]>([]);
  const [repId, setRepId] = useState('');
  const [day, setDay] = useState(new Date().toISOString().slice(0, 10));
  const [scores, setScores] = useState<Record<string, string>>({});
  const [note, setNote] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [saved, setSaved] = useState<number | null>(null);

  async function load() {
    if (!supabase || !seasonId) { setCriteria([]); setReps([]); setEvals([]); return; }
    const { data: c } = await supabase.from('evaluation_criteria')
      .select('id, code, label_ar, max_score, sort_order').eq('season_id', seasonId).eq('is_active', true).order('sort_order');
    setCriteria((c as Crit[]) ?? []);
    const { data: r } = await supabase.from('reps')
      .select('id, full_name, code').eq('season_id', seasonId).eq('status', 'active').order('code');
    const list = (r as Rep[]) ?? [];
    setReps(list);
    setRepId((cur) => (cur && list.some((x) => x.id === cur) ? cur : list[0]?.id ?? ''));
    const { data: e } = await supabase.from('evaluations')
      .select('id, rep_id, eval_date, total, note').eq('season_id', seasonId).order('eval_date', { ascending: false }).limit(50);
    setEvals((e as EvalRow[]) ?? []);
  }

  useEffect(() => { load(); }, [version, seasonId]);

  // existing score sheet for the chosen rep/day
  useEffect(() => {
    (async () => {
      if (!supabase || !repId) return;
      const { data } = await supabase.from('evaluations').select('id, note').eq('rep_id', repId).eq('eval_date', day).limit(1);
      const row = (data as { id: string; note: string | null }[])?.[0];
      if (!row) { setScores({}); setNote(''); return; }
      const { data: sc } = await supabase.from('evaluation_scores').select('criterion_id, score').eq('evaluation_id', row.id);
      const m: Record<string, string> = {};
      ((sc as { criterion_id: string; score: number }[]) ?? []).forEach((x) => { m[x.criterion_id] = String(Number(x.score)); });
      setScores(m);
      setNote(row.note ?? '');
    })();
  }, [repId, day]);

  async function save() {
    if (!supabase || !repId) return;
    setError(null); setSaved(null);
    const { data, error } = await supabase.rpc('save_evaluation', {
      p_rep: repId, p_date: day, p_scores: scores, p_note: note.trim() || null,
    });
    if (error) { setError(friendly(error.message)); return; }
    setSaved(Number(data));
    await load();
  }

  const total = criteria.reduce((a, c) => a + Number(scores[c.id] || 0), 0);
  const maxTotal = criteria.reduce((a, c) => a + Number(c.max_score || 0), 0);

  return (
    <div className="et-grid">
      <div className="et-card">
        <h1 className="et-h1">التقييم</h1>
        <p className="et-sub">درجة لكل معيار من معايير الموسم، والمجموع بيتحسب لوحده من غير إدخال يدوي.</p>
        {!seasonId && <div className="et-empty">اختار موسم من فوق.</div>}
        {seasonId && criteria.length === 0 && <div className="et-empty">مفيش معايير تقييم متعرفة للموسم ده.</div>}

        {criteria.length > 0 && (
          <>
            <div className="et-row" style={{ gap: 8, marginTop: 8 }}>
              <select className="et-input" value={repId} onChange={(e) => setRepId(e.target.value)} style={{ maxWidth: 220 }}>
                {reps.map((r) => <option key={r.id} value={r.id}>{r.full_name}</option>)}
              </select>
              <input className="et-input" type="date" value={day} onChange={(e) => setDay(e.target.value)} style={{ maxWidth: 180 }} />
            </div>

            <div style={{ marginTop: 10 }}>
              {criteria.map((c) => (
                <div key={c.id} className="et-row" style={{ justifyContent: 'space-between', padding: '7px 0', borderBottom: '1px solid var(--line)' }}>
                  <div style={{ flex: '1 1 160px' }}>{c.label_ar}</div>
                  <div className="et-row" style={{ gap: 6 }}>
                    <input className="et-input" type="number" min={0} max={Number(c.max_score)} style={{ maxWidth: 90 }}
                           value={scores[c.id] ?? ''} onChange={(e) => setScores({ ...scores, [c.id]: e.target.value })} />
                    <span className="et-muted">/ {Number(c.max_score)}</span>
                  </div>
                </div>
              ))}
            </div>

            <input className="et-input" placeholder="ملاحظة على التقييم (اختياري)" value={note}
                   onChange={(e) => setNote(e.target.value)} style={{ marginTop: 10 }} />
            <div className="et-row" style={{ gap: 10, marginTop: 10, alignItems: 'center' }}>
              <span className="et-chip ok">المجموع {total} من {maxTotal}</span>
              <button className="et-btn" onClick={save}>حفظ التقييم</button>
              {saved !== null && <span className="et-muted">اتحفظ بمجموع {saved}</span>}
            </div>
            {error && <div className="et-err">{error}</div>}
          </>
        )}
      </div>

      <div className="et-card">
        <h2 className="et-h1" style={{ fontSize: 18 }}>آخر التقييمات</h2>
        {evals.length === 0 && <div className="et-empty">مفيش تقييمات لسه.</div>}
        {evals.map((e) => (
          <div key={e.id} className="et-row" style={{ justifyContent: 'space-between', padding: '8px 0', borderBottom: '1px solid var(--line)' }}>
            <div>
              <div>{reps.find((r) => r.id === e.rep_id)?.full_name ?? '—'}</div>
              <div className="et-muted">{e.eval_date}{e.note ? ` · ${e.note}` : ''}</div>
            </div>
            <span className="et-chip ok">{Number(e.total)}</span>
          </div>
        ))}
      </div>
    </div>
  );
}
