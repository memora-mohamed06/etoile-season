import { useState } from 'react';
import { supabase } from '../supabase';
import type { Profile } from '../types';
import Reps from './Reps';
import Seasons from './Seasons';
import Schedules from './Schedules';

const TABS = [
  { id: 'reps', label: 'المناديب' },
  { id: 'seasons', label: 'المواسم' },
  { id: 'schedules', label: 'المواعيد اليومية' },
] as const;

export default function AdminShell({ profile }: { profile: Profile }) {
  const [tab, setTab] = useState<(typeof TABS)[number]['id']>('reps');
  const [version, setVersion] = useState(0);
  const bump = () => setVersion((v) => v + 1);

  return (
    <div>
      <div className="et-top">
        <b>إدارة مواسم إيتوال</b>
        <div className="et-row" style={{ gap: 8 }}>
          <span style={{ fontSize: 13, opacity: 0.85 }}>{profile.display_name}</span>
          <button className="et-btn-ghost" onClick={() => supabase?.auth.signOut()}>خروج</button>
        </div>
      </div>
      <div className="et-tabs">
        {TABS.map((t) => (
          <button key={t.id} className="et-tab" aria-current={tab === t.id} onClick={() => setTab(t.id)}>{t.label}</button>
        ))}
      </div>
      <div className="et-wrap">
        {tab === 'reps' && <Reps version={version} />}
        {tab === 'seasons' && <Seasons onChanged={bump} />}
        {tab === 'schedules' && <Schedules version={version} />}
      </div>
    </div>
  );
}
