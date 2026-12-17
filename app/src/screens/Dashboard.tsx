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

export default function Dashboard({ version = 0, seasonId = null }: { version?: number; seasonId?: string | null }) {
  const [data, setData] = useState<Today | null>(null);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    (async () => {
      if (!supabase) return;
      setError(null);
      const { data, error } = await supabase.rpc('admin_today', { p_season: seasonId });
      if (error) { setError(friendly(error.message)); return; }
      setData(data as Today);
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
          <div key={c.key} className="et-card" style={{ padding: 14 }}>
            <div className="et-muted">{c.label}</div>
            <div style={{ fontFamily: "'Noto Kufi Arabic',sans-serif", fontSize: 26, lineHeight: 1.3 }}>
              {String(data[c.key] ?? 0)}
            </div>
          </div>
        ))}
      </div>
    </div>
  );
}
