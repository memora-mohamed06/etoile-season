import { useEffect, useState } from 'react';
import { supabase } from '../supabase';
import { friendly } from '../errors';

type ReturnRow = {
  id: string; product_name: string; quantity: number; status: string;
  place_name: string | null; reason_note: string | null; notes: string | null;
  recorded_at: string; rep_id: string;
};

const STATUS_AR: Record<string, string> = { pending: 'منتظر المراجعة', approved: 'مقبول', rejected: 'مرفوض' };

export default function Returns({ version = 0, seasonId = null }: { version?: number; seasonId?: string | null }) {
  const [rows, setRows] = useState<ReturnRow[]>([]);
  const [names, setNames] = useState<Record<string, string>>({});
  const [filter, setFilter] = useState<'pending' | 'all'>('pending');
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState<string | null>(null);

  async function load() {
    if (!supabase || !seasonId) { setRows([]); return; }
    let q = supabase
      .from('returns')
      .select('id, product_name, quantity, status, place_name, reason_note, notes, recorded_at, rep_id')
      .eq('season_id', seasonId)
      .order('recorded_at', { ascending: false })
      .limit(100);
    if (filter === 'pending') q = q.eq('status', 'pending');
    const { data, error } = await q;
    if (error) { setError(friendly(error.message)); return; }
    setRows((data as ReturnRow[]) ?? []);

    const { data: reps } = await supabase.from('reps').select('id, full_name').eq('season_id', seasonId);
    const m: Record<string, string> = {};
    ((reps as { id: string; full_name: string }[]) ?? []).forEach((r) => { m[r.id] = r.full_name; });
    setNames(m);
  }

  useEffect(() => { load(); }, [version, seasonId, filter]);

  async function review(id: string, status: 'approved' | 'rejected') {
    if (!supabase) return;
    setBusy(id); setError(null);
    const { error } = await supabase.rpc('review_return', { p_id: id, p_status: status, p_note: null });
    setBusy(null);
    if (error) { setError(friendly(error.message)); return; }
    await load();
  }

  const totalQty = rows.reduce((a, r) => a + Number(r.quantity || 0), 0);

  return (
    <div className="et-card">
      <div className="et-row" style={{ justifyContent: 'space-between' }}>
        <div>
          <h1 className="et-h1">المرتجعات</h1>
          <p className="et-sub">كل مرتجع بيسجله المندوب من الوجهة، والمدير هو اللي بيقبله أو يرفضه. مفيش مرتجع بيتحسب من غير مراجعة.</p>
        </div>
        <div className="et-row" style={{ gap: 8 }}>
          <span className="et-chip">{rows.length} سجل · {totalQty} قطعة</span>
          <button className={`et-btn-ghost`} onClick={() => setFilter(filter === 'pending' ? 'all' : 'pending')}>
            {filter === 'pending' ? 'اعرض الكل' : 'اعرض المنتظر بس'}
          </button>
        </div>
      </div>
      {error && <div className="et-err">{error}</div>}
      {!seasonId && <div className="et-empty">اختار موسم من فوق.</div>}
      {seasonId && rows.length === 0 && <div className="et-empty">مفيش مرتجعات {filter === 'pending' ? 'منتظرة' : ''} في الموسم ده.</div>}

      {rows.map((r) => (
        <div key={r.id} className="et-row" style={{ justifyContent: 'space-between', padding: '10px 0', borderBottom: '1px solid var(--line)', flexWrap: 'wrap' }}>
          <div style={{ flex: '1 1 240px' }}>
            <div>{r.product_name} · {Number(r.quantity)} قطعة</div>
            <div className="et-muted">
              {names[r.rep_id] ?? 'مندوب'} · {r.place_name ?? '—'} · {new Date(r.recorded_at).toLocaleString('ar-EG')}
              {r.reason_note ? ` · ${r.reason_note}` : ''}
            </div>
          </div>
          <div className="et-row" style={{ gap: 6 }}>
            <span className={`et-chip ${r.status === 'approved' ? 'ok' : r.status === 'rejected' ? 'warn' : ''}`}>
              {STATUS_AR[r.status] ?? r.status}
            </span>
            {r.status === 'pending' && (
              <>
                <button className="et-btn-ghost" disabled={busy === r.id} onClick={() => review(r.id, 'approved')}>قبول</button>
                <button className="et-btn-ghost" disabled={busy === r.id} onClick={() => review(r.id, 'rejected')}>رفض</button>
              </>
            )}
          </div>
        </div>
      ))}
    </div>
  );
}
