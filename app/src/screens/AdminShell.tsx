import { useEffect, useState } from 'react';
import { supabase } from '../supabase';
import type { Profile, Season } from '../types';
import Dashboard from './Dashboard';
import LiveMap from './LiveMap';
import WarehouseControl from './WarehouseControl';
import Reps from './Reps';
import Seasons from './Seasons';
import Schedules from './Schedules';
import Returns from './Returns';
import Evaluations from './Evaluations';
import Dues from './Dues';
import Reports from './Reports';
import Analytics from './Analytics';
import Audit from './Audit';
import Assistant from './Assistant';
import Alerts from './Alerts';
import Users from './Users';
import Settings from './Settings';
import DayPlan from './DayPlan';
import PasswordChange from './PasswordChange';
import Notifications from './Notifications';

const TABS = [
  { id: 'today', label: 'لوحة اليوم' },
  { id: 'map', label: 'الخريطة' },
  { id: 'warehouses', label: 'مركز المخازن' },
  { id: 'reps', label: 'المناديب' },
  { id: 'seasons', label: 'المواسم' },
  { id: 'plan', label: 'توزيع اليوم' },
  { id: 'schedules', label: 'المواعيد اليومية' },
  { id: 'returns', label: 'المرتجعات' },
  { id: 'evals', label: 'التقييم' },
  { id: 'dues', label: 'المستحقات' },
  { id: 'reports', label: 'التقارير' },
  { id: 'analytics', label: 'التحليلات' },
  { id: 'audit', label: 'سجل التدقيق' },
  { id: 'assistant', label: 'المساعد' },
  { id: 'alerts', label: 'التنبيهات' },
  { id: 'users', label: 'المستخدمون' },
  { id: 'settings', label: 'الإعدادات' },
  { id: 'notifs', label: 'الإشعارات' },
] as const;

const STATUS_AR: Record<string, string> = {
  active: 'نشط', draft: 'مسودة', closed: 'مقفول', archived: 'مؤرشف',
};

export default function AdminShell({ profile }: { profile: Profile }) {
  const [tab, setTab] = useState<(typeof TABS)[number]['id']>('today');
  const [version, setVersion] = useState(0);
  const [seasons, setSeasons] = useState<Season[]>([]);
  const [seasonId, setSeasonId] = useState<string | null>(null);
  const bump = () => setVersion((v) => v + 1);

  async function loadSeasons() {
    if (!supabase) return;
    const { data } = await supabase
      .from('seasons')
      .select('id, name, type, starts_on, ends_on, status')
      .order('starts_on', { ascending: false });
    const list = (data as Season[]) ?? [];
    setSeasons(list);
    setSeasonId((cur) => {
      if (cur && list.some((s) => s.id === cur)) return cur;
      return list.find((s) => s.status === 'active')?.id ?? list[0]?.id ?? null;
    });
  }

  useEffect(() => { loadSeasons(); }, [version]);

  const current = seasons.find((s) => s.id === seasonId) ?? null;

  return (
    <div>
      <div className="et-top">
        <b>إدارة مواسم إيتوال</b>
        <div className="et-row" style={{ gap: 8 }}>
          <span style={{ fontSize: 13, opacity: 0.85 }}>{profile.display_name}</span>
          <PasswordChange />
          <button className="et-btn-ghost" onClick={() => supabase?.auth.signOut()}>خروج</button>
        </div>
      </div>

      <div className="et-tabs">
        {TABS.map((t) => (
          <button key={t.id} className="et-tab" aria-current={tab === t.id} onClick={() => setTab(t.id)}>{t.label}</button>
        ))}
      </div>

      {seasons.length > 0 && (
        <div className="et-wrap" style={{ paddingBottom: 0 }}>
          <div className="et-row" style={{ gap: 10, alignItems: 'center', flexWrap: 'wrap' }}>
            <span className="et-muted">الموسم اللي بتشتغل عليه:</span>
            <select
              className="et-input"
              style={{ maxWidth: 320 }}
              value={seasonId ?? ''}
              onChange={(e) => setSeasonId(e.target.value)}
            >
              {seasons.map((s) => (
                <option key={s.id} value={s.id}>
                  {s.name} — {STATUS_AR[s.status] ?? s.status} ({'⁦'}{s.starts_on}{'⁩'} ← {'⁦'}{s.ends_on}{'⁩'})
                </option>
              ))}
            </select>
            {current && current.status !== 'active' && (
              <span className="et-chip warn">الموسم ده مش النشط، الأرقام بتاعته للعرض والمراجعة</span>
            )}
          </div>
        </div>
      )}

      <div className="et-wrap">
        {tab === 'today' && <Dashboard version={version} seasonId={seasonId} />}
        {tab === 'map' && <LiveMap version={version} seasonId={seasonId} />}
        {tab === 'warehouses' && <WarehouseControl version={version} seasonId={seasonId} />}
        {tab === 'reps' && <Reps version={version} seasonId={seasonId} seasonName={current?.name ?? null} />}
        {tab === 'seasons' && <Seasons onChanged={bump} />}
        {tab === 'schedules' && <Schedules version={version} seasonId={seasonId} />}
        {tab === 'returns' && <Returns version={version} seasonId={seasonId} />}
        {tab === 'evals' && <Evaluations version={version} seasonId={seasonId} />}
        {tab === 'dues' && <Dues version={version} seasonId={seasonId} />}
        {tab === 'reports' && <Reports version={version} seasonId={seasonId} />}
        {tab === 'analytics' && <Analytics version={version} seasonId={seasonId} />}
        {tab === 'audit' && <Audit version={version} />}
        {tab === 'assistant' && <Assistant seasonId={seasonId} />}
        {tab === 'alerts' && <Alerts version={version} seasonId={seasonId} />}
        {tab === 'users' && <Users version={version} />}
        {tab === 'plan' && <DayPlan seasonId={seasonId} />}
        {tab === 'settings' && <Settings version={version} seasonId={seasonId} />}
        {tab === 'notifs' && <Notifications version={version} />}
      </div>
    </div>
  );
}
