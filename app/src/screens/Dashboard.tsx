import { useEffect, useState } from 'react';
import { supabase } from '../supabase';
import { friendly } from '../errors';

type Today = {
  season: { id: string; name: string } | null;
  reps_total: number; arrived: number; late: number; not_arrived: number;
  loading: number; on_road: number; back: number;
  destinations_done: number; destinations_planned: number;
  returns_today: number; alerts_open: number;
};

const CARDS: { key: keyof Today; label: string }[] = [
  { key: 'reps_total', label: 'مناديب نشطين' },
  { key: 'arrived', label: 'وصلوا المخزن' },
  { key: 'late', label: 'متأخرين' },
  { key: 'not_arrived', label: 'لسه ما وصلوش' },
  { key: 'loading', label: 'داخل التحميل' },
  { key: 'on_road', label: 'في الطريق' },
  { key: 'back', label: 'رجعوا / خلصوا' },
  { key: 'destinations_done', label: 'وجهات تمت' },
  { key: 'destinations_planned', label: 'وجهات مخططة' },
  { key: 'returns_today', label: 'مرتجعات اليوم' },
  { key: 'alerts_open', label: 'تنبيهات مفتوحة' },
];

type Person = {
  rep_id: string; full_name: string; code: string | null; work_state: string;
  arrived_at: string | null; late_minutes: number | null; scheduled_at: string | null;
  destinations_done: number; destinations_total: number;
};

const STATE_AR: Record<string, string> = {
  not_started: 'لسه ما بدأش', arrived_warehouse: 'وصل المخزن', vehicle_in: 'دخلت العربية',
  loading: 'داخل التحميل', load_done: 'خلص التحميل', locked: 'العربية مقفولة',
  departed: 'في الطريق', en_route: 'في الطريق', at_destination: 'عند وجهة',
  all_destinations_done: 'خلص الوجهات', back_at_warehouse: 'رجع المخزن', day_closed: 'خلص يومه',
};

export default function Dashboard({ version = 0, seasonId = null }: { version?: number; seasonId?: string | null }) {
  const [data, setData] = useState<Today | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [people, setPeople] = useState<Person[]>([]);
  const [open, setOpen] = useState<string | null>(null);

  useEffect(() => {
    (async () => {
      if (!supabase) return;
      setError(null);
      const { data, error } = await supabase.rpc('admin_today', { p_season: seasonId });
      if (error) { setError(friendly(error.message)); return; }
      setData(data as Today);
      const { data: p } = await supabase.rpc('today_people', { p_season: seasonId });
      setPeople((p as Person[]) ?? []);
    })();
  }, [version, seasonId]);

  if (error) return <div className="et-card"><div className="et-err">{error}</div></div>;
  if (!data) return <div className="et-empty">جارٍ التحميل…</div>;
  if (!data.season) return <div className="et-card"><div className="et-empty">اختار موسم من فوق.</div></div>;

  return (
    <div>
      <div className="et-card" style={{ marginBottom: 12 }}>
        <h1 className="et-h1">لوحة اليوم</h1>
        <p className="et-sub">{data.season.name} · {new Date().toLocaleDateString('ar-EG', { weekday: 'long', day: 'numeric', month: 'long' })}</p>
      </div>
      <div className="et-grid" style={{ gridTemplateColumns: 'repeat(auto-fill, minmax(150px, 1fr))' }}>
        {CARDS.map((c) => (
          <div key={c.key} className="et-card" style={{ padding: 14, cursor: 'pointer' }}
               onClick={() => setOpen(open === c.key ? null : c.key)}>
            <div className="et-muted">{c.label}</div>
            <div style={{ fontFamily: "'Noto Kufi Arabic',sans-serif", fontSize: 26, lineHeight: 1.3 }}>
              {String(data[c.key] ?? 0)}
            </div>
          </div>
        ))}
      </div>

      {open && (
        <div className="et-card" style={{ marginTop: 12 }}>
          <div className="et-row" style={{ justifyContent: 'space-between' }}>
            <b>{CARDS.find((c) => c.key === open)?.label}</b>
            <button className="et-btn-ghost" onClick={() => setOpen(null)}>إغلاق</button>
          </div>
          <div style={{ marginTop: 8 }}>
            {filterPeople(people, open).map((p) => (
              <div key={p.rep_id} className="et-row" style={{ justifyContent: 'space-between', padding: '7px 0', borderBottom: '1px solid var(--line)' }}>
                <div>
                  <div>{p.full_name} <span className="et-muted">{p.code ?? ''}</span></div>
                  <div className="et-muted">
                    {STATE_AR[p.work_state] ?? p.work_state}
                    {p.late_minutes ? ` · تأخير ${p.late_minutes} دقيقة` : p.arrived_at ? ' · في الميعاد' : ''}
                    {p.scheduled_at ? ` · الميعاد ${p.scheduled_at.slice(0, 5)}` : ''}
                  </div>
                </div>
                <span className="et-chip">وجهات {p.destinations_done}/{p.destinations_total}</span>
              </div>
            ))}
            {filterPeople(people, open).length === 0 && <div className="et-empty">مفيش حد في الحالة دي.</div>}
          </div>
        </div>
      )}
    </div>
  );
}

function filterPeople(people: Person[], key: string): Person[] {
  switch (key) {
    case 'arrived': return people.filter((p) => p.arrived_at);
    case 'late': return people.filter((p) => (p.late_minutes ?? 0) > 0);
    case 'not_arrived': return people.filter((p) => !p.arrived_at);
    case 'loading': return people.filter((p) => ['vehicle_in', 'loading', 'load_done', 'locked'].includes(p.work_state));
    case 'on_road': return people.filter((p) => ['departed', 'en_route', 'at_destination', 'all_destinations_done'].includes(p.work_state));
    case 'back': return people.filter((p) => ['back_at_warehouse', 'day_closed'].includes(p.work_state));
    case 'reps_total': return people;
    default: return [];
  }
}
