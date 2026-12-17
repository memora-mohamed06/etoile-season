import { useEffect, useState } from 'react';
import { supabase } from '../supabase';
import { friendly } from '../errors';

type Notif = {
  id: string; title: string; body: string | null; channel: string;
  status: string; created_at: string; read_at: string | null;
};

// In-app notifications. Rows are personal: each user sees only their own (RLS), and marking one
// read only changes their own row.
export default function Notifications({ version = 0 }: { version?: number }) {
  const [rows, setRows] = useState<Notif[]>([]);
  const [error, setError] = useState<string | null>(null);

  async function load() {
    if (!supabase) return;
    const { data, error } = await supabase
      .from('notifications')
      .select('id, title, body, channel, status, created_at, read_at')
      .order('created_at', { ascending: false })
      .limit(100);
    if (error) { setError(friendly(error.message)); return; }
    setRows((data as Notif[]) ?? []);
  }

  useEffect(() => { load(); }, [version]);

  async function markRead(id: string) {
    if (!supabase) return;
    const { error } = await supabase.from('notifications').update({ read_at: new Date().toISOString() }).eq('id', id);
    if (error) { setError(friendly(error.message)); return; }
    await load();
  }

  const unread = rows.filter((r) => !r.read_at).length;

  return (
    <div className="et-card">
      <div className="et-row" style={{ justifyContent: 'space-between' }}>
        <div>
          <h1 className="et-h1">الإشعارات</h1>
          <p className="et-sub">الإشعارات اللي وصلتلك انت بس. اللي بيوصل على تليجرام بيتسجل هنا كمان بحالته.</p>
        </div>
        <span className={`et-chip ${unread ? 'warn' : 'ok'}`}>{unread ? `${unread} غير مقروء` : 'كله مقروء'}</span>
      </div>
      {error && <div className="et-err">{error}</div>}
      {rows.length === 0 && <div className="et-empty">مفيش إشعارات لسه.</div>}
      {rows.map((n) => (
        <div key={n.id} className="et-row" style={{ justifyContent: 'space-between', padding: '9px 0', borderBottom: '1px solid var(--line)', flexWrap: 'wrap' }}>
          <div style={{ flex: '1 1 240px' }}>
            <div>{n.title} {!n.read_at && <span className="et-chip warn">جديد</span>}</div>
            <div className="et-muted">
              {new Date(n.created_at).toLocaleString('ar-EG')}
              {n.body ? ` · ${n.body}` : ''}
              {n.status ? ` · ${n.status}` : ''}
            </div>
          </div>
          {!n.read_at && <button className="et-btn-ghost" onClick={() => markRead(n.id)}>علّمه مقروء</button>}
        </div>
      ))}
    </div>
  );
}
