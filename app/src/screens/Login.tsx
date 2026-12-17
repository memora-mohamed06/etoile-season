import { useState } from 'react';
import { supabase, repEmail } from '../supabase';

export default function Login({ onDone }: { onDone: () => void }) {
  const [code, setCode] = useState('');
  const [name, setName] = useState<string | null>(null);
  const [password, setPassword] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [mode, setMode] = useState<'rep' | 'admin'>('rep');

  async function lookup(value: string) {
    setCode(value); setName(null); setError(null);
    if (mode !== 'rep' || value.trim().length < 3 || !supabase) return;
    const { data, error } = await supabase.rpc('rep_lookup', { p_code: value.trim() });
    if (error) return;
    const row = Array.isArray(data) ? data[0] : null;
    if (row?.full_name) setName(row.full_name);
  }

  async function submit(e: React.FormEvent) {
    e.preventDefault();
    if (!supabase) return;
    setBusy(true); setError(null);
    const email = mode === 'rep' ? repEmail(code) : code.trim();
    const { error } = await supabase.auth.signInWithPassword({ email, password });
    setBusy(false);
    if (error) { setError('الكود أو كلمة المرور غير صحيحة'); return; }
    onDone();
  }

  return (
    <div className="et-login">
      <form className="et-login-box et-card" onSubmit={submit}>
        <div className="et-brand">
          <div className="et-brand-mark">ETOILE SEASON MANAGEMENT</div>
          <div className="et-brand-ar">إدارة مواسم إيتوال</div>
        </div>

        <div className="et-row" style={{ justifyContent: 'center', marginBottom: 6 }}>
          <button type="button" className="et-tab" aria-current={mode === 'rep'} onClick={() => { setMode('rep'); setCode(''); setName(null); }}>مندوب</button>
          <button type="button" className="et-tab" aria-current={mode === 'admin'} onClick={() => { setMode('admin'); setCode(''); setName(null); }}>إدارة</button>
        </div>

        <label className="et-label" htmlFor="code">{mode === 'rep' ? 'كود المندوب' : 'البريد الإلكتروني'}</label>
        <input id="code" className="et-input" value={code} onChange={(e) => lookup(e.target.value)}
               inputMode={mode === 'rep' ? 'numeric' : 'email'} autoComplete="username"
               placeholder={mode === 'rep' ? '1001' : 'name@etoile.com'} />

        {name && <div className="et-name">{name}</div>}

        <label className="et-label" htmlFor="pw">كلمة المرور</label>
        <input id="pw" className="et-input" type="password" value={password}
               onChange={(e) => setPassword(e.target.value)} autoComplete="current-password" />

        {error && <div className="et-err">{error}</div>}

        <button className="et-btn" disabled={busy || !code || !password}>
          {busy ? 'جارٍ الدخول…' : 'دخول'}
        </button>
        <div className="et-note">الدخول بكود المندوب. الحساب مش مربوط بجهاز، وتقدر تدخل من أي هاتف.</div>
      </form>
    </div>
  );
}
