import { useEffect, useState } from 'react';
import { supabase } from '../supabase';
import DateField from '../DateField';
import type { Season } from '../types';

export default function Seasons({ onChanged }: { onChanged?: () => void }) {
  const [seasons, setSeasons] = useState<Season[]>([]);
  const [name, setName] = useState('');
  const [start, setStart] = useState('');
  const [end, setEnd] = useState('');
  const [type, setType] = useState('ramadan');
  const [error, setError] = useState<string | null>(null);

  async function load() {
    if (!supabase) return;
    const { data } = await supabase.from('seasons').select('*').order('starts_on', { ascending: false });
    setSeasons((data as Season[]) ?? []);
  }
  useEffect(() => { load(); }, []);

  async function create() {
    setError(null);
    const { error } = await supabase!.rpc('create_season', {
      p_name: name, p_type: type, p_starts: start, p_ends: end,
    });
    if (error) { setError(error.message); return; }
    setName(''); setStart(''); setEnd(''); await load(); onChanged?.();
  }

  async function activate(id: string) {
    const { error } = await supabase!.rpc('activate_season', { p_season: id });
    if (error) { setError(error.message); return; }
    await load(); onChanged?.();
  }

  return (
    <div className="et-grid">
      <div className="et-card">
        <h1 className="et-h1">المواسم</h1>
        <p className="et-sub">موسم واحد نشط في نفس الوقت، والباقي محفوظ وأرشيفه منفصل.</p>
        {error && <div className="et-err">{error}</div>}
        <div style={{ marginTop: 10 }}>
          {seasons.length === 0 && <div className="et-empty">مفيش مواسم بعد.</div>}
          {seasons.map((s) => (
            <div key={s.id} className="et-row" style={{ justifyContent: 'space-between', padding: '9px 0', borderBottom: '1px solid var(--line)' }}>
              <div>
                <div>{s.name}</div>
                <div className="et-muted">{s.starts_on} ← {s.ends_on}</div>
              </div>
              {s.status === 'active'
                ? <span className="et-chip ok">نشط</span>
                : <button className="et-btn-ghost" onClick={() => activate(s.id)}>تفعيل</button>}
            </div>
          ))}
        </div>
      </div>

      <div className="et-card">
        <h2 className="et-h1" style={{ fontSize: 18 }}>موسم جديد</h2>
        <label className="et-label">اسم الموسم</label>
        <input className="et-input" value={name} onChange={(e) => setName(e.target.value)} placeholder="رمضان ١٤٤٨" />
        <label className="et-label">النوع</label>
        <select className="et-input" value={type} onChange={(e) => setType(e.target.value)}>
          <option value="ramadan">رمضان</option>
          <option value="mawlid">المولد النبوي</option>
          <option value="other">أخرى</option>
        </select>
        <label className="et-label">من</label>
        <DateField value={start} onChange={setStart} />
        <label className="et-label">إلى</label>
        <DateField value={end} onChange={setEnd} />
        <button className="et-btn" disabled={!name || !start || !end} onClick={create}>إنشاء</button>
      </div>
    </div>
  );
}
