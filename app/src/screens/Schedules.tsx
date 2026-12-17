import { useEffect, useState } from 'react';
import { supabase } from '../supabase';
import type { Rep, Schedule, Season } from '../types';

export default function Schedules({ version = 0, seasonId = null }: { version?: number; seasonId?: string | null }) {
  const [season, setSeason] = useState<Season | null>(null);
  const [reps, setReps] = useState<Rep[]>([]);
  const [day, setDay] = useState(new Date().toISOString().slice(0, 10));
  const [rows, setRows] = useState<Schedule[]>([]);
  const [times, setTimes] = useState<Record<string, string>>({});
  const [grace, setGrace] = useState<Record<string, string>>({});
  const [error, setError] = useState<string | null>(null);
  const [saved, setSaved] = useState<string | null>(null);

  async function load() {
    if (!supabase) return;
    if (!seasonId) { setSeason(null); setReps([]); setRows([]); return; }
    const { data: seasons } = await supabase.from('seasons').select('*').eq('id', seasonId).limit(1);
    const s = (seasons?.[0] as Season) ?? null;
    setSeason(s);
    if (!s) return;
    const { data: rs } = await supabase.from('reps').select('*').eq('season_id', s.id).eq('status', 'active').order('code');
    setReps((rs as Rep[]) ?? []);
    const { data: sch } = await supabase.from('daily_schedules').select('*').eq('work_date', day);
    const list = (sch as Schedule[]) ?? [];
    setRows(list);
    const t: Record<string, string> = {}; const g: Record<string, string> = {};
    list.forEach((r) => { t[r.rep_id] = r.required_arrival_at?.slice(0, 5) ?? ''; g[r.rep_id] = String(r.grace_minutes); });
    setTimes(t); setGrace(g);
  }
  useEffect(() => { load(); }, [day, version, seasonId]);

  async function save(repId: string) {
    setError(null); setSaved(null);
    const t = times[repId];
    if (!t) { setError('اكتب الميعاد الأول'); return; }
    const { error } = await supabase!.rpc('set_daily_schedule', {
      p_rep: repId, p_date: day, p_arrival: t, p_grace: Number(grace[repId] ?? 10), p_note: 'من لوحة الإدارة',
    });
    if (error) { setError(error.message); return; }
    setSaved(repId); await load();
  }

  return (
    <div className="et-card">
      <h1 className="et-h1">المواعيد اليومية</h1>
      <p className="et-sub">ميعاد الحضور بيتحدد لكل مندوب كل يوم على حدة. التأخير والتقييم والتنبيهات كلهم بيقروا من هنا.</p>
      <label className="et-label">اليوم</label>
      <input className="et-input" type="date" value={day} onChange={(e) => setDay(e.target.value)} style={{ maxWidth: 220 }} />
      {error && <div className="et-err">{error}</div>}
      {!season && <div className="et-empty">اختار موسم من فوق.</div>}
      <div style={{ marginTop: 12 }}>
        {reps.map((r) => {
          const has = rows.some((s) => s.rep_id === r.id);
          return (
            <div key={r.id} className="et-row" style={{ padding: '9px 0', borderBottom: '1px solid var(--line)' }}>
              <div style={{ flex: '1 1 160px' }}>
                <div>{r.full_name}</div>
                <div className="et-muted">{r.code ?? 'بدون كود'} {has ? '· محدد' : '· مش محدد'}</div>
              </div>
              <input className="et-input" type="time" style={{ maxWidth: 120 }}
                     value={times[r.id] ?? ''} onChange={(e) => setTimes({ ...times, [r.id]: e.target.value })} />
              <input className="et-input" type="number" style={{ maxWidth: 90 }} placeholder="سماح"
                     value={grace[r.id] ?? '10'} onChange={(e) => setGrace({ ...grace, [r.id]: e.target.value })} />
              <button className="et-btn-ghost" onClick={() => save(r.id)}>
                {saved === r.id ? 'اتحفظ' : 'حفظ'}
              </button>
            </div>
          );
        })}
        {season && reps.length === 0 && <div className="et-empty">مفيش مناديب نشطين.</div>}
      </div>
    </div>
  );
}
