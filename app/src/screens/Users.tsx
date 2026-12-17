import { useEffect, useState } from 'react';
import { supabase } from '../supabase';
import { friendly } from '../errors';

type User = {
  id: string; email: string | null; display_name: string; role: string; is_active: boolean;
  overrides: Record<string, boolean>;
};
type Perm = { code: string; label_ar: string; category: string };

const ROLE_AR: Record<string, string> = {
  super_admin: 'مدير عام', season_manager: 'مدير موسم',
  warehouse_supervisor: 'مسؤول مخزن', rep: 'مندوب',
};

export default function Users({ version = 0 }: { version?: number }) {
  const [users, setUsers] = useState<User[]>([]);
  const [perms, setPerms] = useState<Perm[]>([]);
  const [roleMap, setRoleMap] = useState<Record<string, string[]>>({});
  const [open, setOpen] = useState<string | null>(null);
  const [q, setQ] = useState('');
  const [error, setError] = useState<string | null>(null);

  async function load() {
    if (!supabase) return;
    const { data, error } = await supabase.rpc('users_admin');
    if (error) { setError(friendly(error.message)); return; }
    setUsers((data as User[]) ?? []);
    const { data: p } = await supabase.rpc('permission_catalog');
    setPerms((p as Perm[]) ?? []);
    const { data: m } = await supabase.rpc('role_permissions_map');
    setRoleMap((m as Record<string, string[]>) ?? {});
  }

  useEffect(() => { load(); }, [version]);

  async function setRole(u: User, role: string) {
    if (!supabase) return;
    setError(null);
    const { error } = await supabase.rpc('set_user_role', { p_user: u.id, p_role: role });
    if (error) { setError(friendly(error.message)); return; }
    await load();
  }

  async function setActive(u: User, active: boolean) {
    if (!supabase) return;
    setError(null);
    const { error } = await supabase.rpc('set_user_active', { p_user: u.id, p_active: active });
    if (error) { setError(friendly(error.message)); return; }
    await load();
  }

  async function setOverride(u: User, perm: string, allowed: boolean | null) {
    if (!supabase) return;
    setError(null);
    const { error } = await supabase.rpc('set_override', { p_user: u.id, p_perm: perm, p_allowed: allowed });
    if (error) { setError(friendly(error.message)); return; }
    await load();
  }

  const effective = (u: User, code: string) =>
    code in u.overrides ? u.overrides[code] : (roleMap[u.role] ?? []).includes(code);

  const filtered = q.trim()
    ? perms.filter((p) => p.label_ar.includes(q.trim()) || p.code.includes(q.trim()))
    : perms;

  const byCategory = filtered.reduce<Record<string, Perm[]>>((acc, p) => {
    (acc[p.category] ||= []).push(p); return acc;
  }, {});

  return (
    <div className="et-card">
      <h1 className="et-h1">المستخدمون والصلاحيات</h1>
      <p className="et-sub">
        الصلاحيات متطبقة في قاعدة البيانات نفسها، مش بإخفاء أزرار. الدور بيحدد الصلاحيات الافتراضية، وتقدر تدي أو تمنع صلاحية لمستخدم بعينه.
      </p>
      {error && <div className="et-err">{error}</div>}
      {users.length === 0 && <div className="et-empty">مفيش مستخدمين أو مش معاك صلاحية عرضهم.</div>}

      {users.map((u) => (
        <div key={u.id} style={{ padding: '10px 0', borderBottom: '1px solid var(--line)' }}>
          <div className="et-row" style={{ justifyContent: 'space-between', flexWrap: 'wrap' }}>
            <div style={{ flex: '1 1 220px' }}>
              <div>{u.display_name} {!u.is_active && <span className="et-chip warn">موقوف</span>}</div>
              <div className="et-muted">{u.email ?? '—'}</div>
            </div>
            <div className="et-row" style={{ gap: 6 }}>
              <select className="et-input" style={{ maxWidth: 150 }} value={u.role} onChange={(e) => setRole(u, e.target.value)}>
                {Object.entries(ROLE_AR).map(([k, v]) => <option key={k} value={k}>{v}</option>)}
              </select>
              <button className="et-btn-ghost" onClick={() => setActive(u, !u.is_active)}>
                {u.is_active ? 'إيقاف' : 'تفعيل'}
              </button>
              <button className="et-btn-ghost" onClick={() => setOpen(open === u.id ? null : u.id)}>
                {open === u.id ? 'إغلاق' : 'الصلاحيات'}
              </button>
            </div>
          </div>

          {open === u.id && (
            <div style={{ marginTop: 8 }}>
              <input className="et-input" placeholder="ابحث في الصلاحيات" value={q}
                     onChange={(e) => setQ(e.target.value)} style={{ marginBottom: 8 }} />
              {Object.entries(byCategory).map(([cat, list]) => (
                <div key={cat} style={{ marginBottom: 8 }}>
                  <div className="et-muted" style={{ fontSize: 12 }}>{cat}</div>
                  {list.map((p) => {
                    const fromRole = (roleMap[u.role] ?? []).includes(p.code);
                    const override = p.code in u.overrides ? u.overrides[p.code] : null;
                    return (
                      <div key={p.code} className="et-row" style={{ justifyContent: 'space-between', padding: '4px 0' }}>
                        <span style={{ fontSize: 13 }}>{p.label_ar}</span>
                        <div className="et-row" style={{ gap: 4 }}>
                          <span className="et-muted" style={{ fontSize: 11 }}>{fromRole ? 'من الدور' : 'مش من الدور'}</span>
                          <button className={`et-chip ${effective(u, p.code) ? 'ok' : 'warn'}`} style={{ cursor: 'pointer' }}
                                  onClick={() => setOverride(u, p.code, !effective(u, p.code))}>
                            {effective(u, p.code) ? 'مسموح' : 'ممنوع'}
                          </button>
                          {override !== null && (
                            <button className="et-chip" style={{ cursor: 'pointer' }} onClick={() => setOverride(u, p.code, null)}>
                              رجّع للدور
                            </button>
                          )}
                        </div>
                      </div>
                    );
                  })}
                </div>
              ))}
            </div>
          )}
        </div>
      ))}
    </div>
  );
}
