import { useState } from 'react';
import { supabase } from '../supabase';
import { friendly } from '../errors';

// Changing your own password. Supabase Auth does the hashing; the app never stores it.
export default function PasswordChange() {
  const [open, setOpen] = useState(false);
  const [pw, setPw] = useState('');
  const [pw2, setPw2] = useState('');
  const [msg, setMsg] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  async function save() {
    setError(null); setMsg(null);
    if (pw.length < 8) { setError('كلمة السر لازم ٨ حروف على الأقل.'); return; }
    if (pw !== pw2) { setError('الكلمتين مش متطابقين.'); return; }
    if (!supabase) return;
    setBusy(true);
    const { error } = await supabase.auth.updateUser({ password: pw });
    setBusy(false);
    if (error) { setError(friendly(error.message)); return; }
    setPw(''); setPw2(''); setMsg('اتغيرت كلمة السر.');
  }

  if (!open) return <button className="et-btn-ghost" onClick={() => { setOpen(true); setMsg(null); }}>كلمة السر</button>;

  return (
    <div className="et-card" style={{ position: 'fixed', inset: 'auto 16px 16px 16px', maxWidth: 380, zIndex: 50 }}>
      <div className="et-row" style={{ justifyContent: 'space-between' }}>
        <b>تغيير كلمة السر</b>
        <button className="et-btn-ghost" onClick={() => setOpen(false)}>إغلاق</button>
      </div>
      <input className="et-input" type="password" placeholder="كلمة السر الجديدة" value={pw}
             onChange={(e) => setPw(e.target.value)} style={{ marginTop: 8 }} />
      <input className="et-input" type="password" placeholder="تأكيد كلمة السر" value={pw2}
             onChange={(e) => setPw2(e.target.value)} style={{ marginTop: 6 }} />
      {error && <div className="et-err">{error}</div>}
      {msg && <div className="et-ok">{msg}</div>}
      <button className="et-btn" disabled={busy} onClick={save} style={{ marginTop: 8 }}>
        {busy ? 'بيتحفظ…' : 'حفظ'}
      </button>
    </div>
  );
}
