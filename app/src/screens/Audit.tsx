import { useEffect, useState } from 'react';
import { supabase } from '../supabase';
import { friendly } from '../errors';

type AuditRow = {
  id: string; action: string; table_name: string; record_id: string | null;
  actor_name: string | null; actor_role: string | null; reason: string | null;
  occurred_at: string; hash: string;
};

const ACTION_AR: Record<string, string> = {
  INSERT: 'إضافة', UPDATE: 'تعديل', DELETE: 'حذف',
};

export default function Audit({ version = 0 }: { version?: number }) {
  const [rows, setRows] = useState<AuditRow[]>([]);
  const [chain, setChain] = useState<boolean | null>(null);
  const [error, setError] = useState<string | null>(null);

  async function load() {
    if (!supabase) return;
    const { data, error } = await supabase.rpc('audit_page', { p_limit: 200, p_action: null });
    if (error) { setError(friendly(error.message)); return; }
    setRows((data as AuditRow[]) ?? []);
  }

  async function verify() {
    if (!supabase) return;
    setError(null); setChain(null);
    const { data, error } = await supabase.rpc('verify_audit_chain');
    if (error) { setError(friendly(error.message)); return; }
    setChain(Boolean(data));
  }

  useEffect(() => { load(); }, [version]);

  return (
    <div className="et-card">
      <div className="et-row" style={{ justifyContent: 'space-between' }}>
        <div>
          <h1 className="et-h1">سجل التدقيق</h1>
          <p className="et-sub">كل إضافة وتعديل وحذف بيتسجل بمين عمله وامتى، وكل سطر مربوط باللي قبله بسلسلة تحقق. لو حد عدّل في الداتابيز من برّه السلسلة بتتكسر.</p>
        </div>
        <div className="et-row" style={{ gap: 8 }}>
          <button className="et-btn-ghost" onClick={verify}>تحقق من السلسلة</button>
          <span className={`et-chip ${chain === null ? '' : chain ? 'ok' : 'warn'}`}>
            {chain === null ? 'مش متحقق' : chain ? 'السلسلة سليمة' : 'السلسلة مكسورة'}
          </span>
        </div>
      </div>

      {error && <div className="et-err">{error}</div>}
      {rows.length === 0 && <div className="et-empty">مفيش حركة مسجلة.</div>}

      <div style={{ marginTop: 10 }}>
        {rows.map((r) => (
          <div key={r.id} className="et-row" style={{ justifyContent: 'space-between', padding: '7px 0', borderBottom: '1px solid var(--line)', flexWrap: 'wrap' }}>
            <div style={{ flex: '1 1 260px' }}>
              <div>{ACTION_AR[r.action] ?? r.action} · {r.table_name}</div>
              <div className="et-muted">
                {r.actor_name ?? r.actor_role ?? 'نظام'} · {new Date(r.occurred_at).toLocaleString('ar-EG')}
                {r.reason ? ` · ${r.reason}` : ''}
              </div>
            </div>
            <span className="et-muted" style={{ fontFamily: 'monospace', fontSize: 11 }}>{r.hash?.slice(0, 10)}</span>
          </div>
        ))}
      </div>
    </div>
  );
}
