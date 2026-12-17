import { useEffect, useState } from 'react';
import { supabase, configured } from './supabase';
import type { Profile } from './types';
import Login from './screens/Login';
import AdminShell from './screens/AdminShell';
import RepHome from './screens/RepHome';

export default function App() {
  const [loading, setLoading] = useState(true);
  const [profile, setProfile] = useState<Profile | null>(null);

  async function loadProfile() {
    if (!supabase) { setLoading(false); return; }
    const { data: { session } } = await supabase.auth.getSession();
    if (!session) { setProfile(null); setLoading(false); return; }
    const { data } = await supabase
      .from('users').select('id, display_name, role, warehouse_id').eq('id', session.user.id).single();
    setProfile((data as Profile) ?? null);
    setLoading(false);
  }

  useEffect(() => {
    loadProfile();
    if (!supabase) return;
    const { data } = supabase.auth.onAuthStateChange(() => { loadProfile(); });
    return () => data.subscription.unsubscribe();
  }, []);

  if (!configured) return <NotConfigured />;
  if (loading) return <div className="et-empty">جارٍ التحميل…</div>;
  if (!profile) return <Login onDone={loadProfile} />;
  if (profile.role === 'rep') return <RepHome profile={profile} />;
  return <AdminShell profile={profile} />;
}

function NotConfigured() {
  return (
    <div className="et-login">
      <div className="et-login-box et-card">
        <div className="et-brand">
          <div className="et-brand-mark">ETOILE SEASON MANAGEMENT</div>
          <div className="et-brand-ar">إدارة مواسم إيتوال</div>
        </div>
        <div className="et-err">
          التطبيق مش متوصل بقاعدة البيانات. محتاج عنوان المشروع ومفتاح anon في متغيّرات البناء
          (VITE_SUPABASE_URL و VITE_SUPABASE_ANON_KEY).
        </div>
        <div className="et-note">
          مفيش بيانات وهمية هنا: لحد ما الاتصال يتظبط، الشاشة دي هي كل اللي بيظهر.
        </div>
      </div>
    </div>
  );
}
