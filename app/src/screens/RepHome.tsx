import { useCallback, useEffect, useState } from 'react';
import { supabase } from '../supabase';
import { getFix, distanceM } from '../geo';
import { friendly } from '../errors';
import { call, flush, pendingCount } from '../offline';
import PasswordChange from './PasswordChange';
import { startTracking, stopTracking, trackingOn, isNative } from '../tracking';
import type { Profile } from '../types';

type Dest = { id: string; seq: number; status: string; name: string; lat: number | null; lng: number | null; radius_m: number };
type Day = {
  rep: { id: string; code: string | null; full_name: string; max_destinations: number } | null;
  season: { name: string } | null;
  warehouse: { id: string; name: string; lat: number | null; lng: number | null; geofence_radius_m: number; departure_distance_m: number } | null;
  schedule: { required_arrival_at: string; grace_minutes: number; note: string | null } | null;
  visit: { arrived_at: string; late_minutes: number | null } | null;
  trip: { id: string; status: string; work_state: string } | null;
  stages: { stage: string; occurred_at: string }[];
  destinations: Dest[];
  returns_count: number;
};

const STATE_AR: Record<string, string> = {
  not_started: 'لم يبدأ', arrived_warehouse: 'وصل المخزن', vehicle_in: 'السيارة داخل المخزن',
  loading: 'تحت التحميل', load_done: 'انتهى التحميل', locked: 'السيارة مقفولة',
  departed: 'في الطريق', at_destination: 'وصل وجهة', all_destinations_done: 'خلص الوجهات',
  back_at_warehouse: 'عاد للمخزن', day_closed: 'انتهى يوم العمل',
};

const STAGE_AR: Record<string, string> = {
  vehicle_in: 'دخول السيارة', load_start: 'بداية التحميل', load_end: 'نهاية التحميل',
  vehicle_lock: 'قفل السيارة', departure: 'المغادرة', return_to_warehouse: 'العودة للمخزن', day_closed: 'إنهاء اليوم',
};

const NEXT: Record<string, string | null> = {
  '': 'vehicle_in', vehicle_in: 'load_start', load_start: 'load_end', load_end: 'vehicle_lock',
  vehicle_lock: 'departure', departure: 'return_to_warehouse', return_to_warehouse: 'day_closed',
};

export default function RepHome({ profile }: { profile: Profile }) {
  const [day, setDay] = useState<Day | null>(null);
  const [busy, setBusy] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [info, setInfo] = useState<string | null>(null);
  const [skipFor, setSkipFor] = useState<string | null>(null);
  const [skipReason, setSkipReason] = useState('');
  const [reasons, setReasons] = useState<{ id: string; name: string }[]>([]);
  const [myReturns, setMyReturns] = useState<{ id: string; product_name: string; quantity: number; status: string; place_name: string | null }[]>([]);
  const [retFor, setRetFor] = useState<string | null>(null);
  const [ret, setRet] = useState({ product: '', qty: '1', reason: '', note: '' });
  const [queued, setQueued] = useState(pendingCount());
  const [online, setOnline] = useState(typeof navigator === 'undefined' ? true : navigator.onLine);
  const [syncing, setSyncing] = useState(false);
  const [tracking, setTracking] = useState(trackingOn());
  const [trackMsg, setTrackMsg] = useState<string | null>(null);

  const load = useCallback(async () => {
    if (!supabase) return;
    const { data, error } = await supabase.rpc('my_day');
    if (error) { setError(friendly(error.message)); return; }
    setDay(data as Day);
  }, []);

  useEffect(() => { load(); }, [load]);

  // Offline queue: keep the counter in step and replay as soon as we are back.
  useEffect(() => {
    const onQueue = () => setQueued(pendingCount());
    const onOnline = async () => {
      setOnline(true);
      if (pendingCount() > 0) { setSyncing(true); await flush(); setSyncing(false); onQueue(); await load(); }
    };
    const onOffline = () => setOnline(false);
    window.addEventListener('etoile-queue', onQueue as EventListener);
    window.addEventListener('online', onOnline);
    window.addEventListener('offline', onOffline);
    if (navigator.onLine && pendingCount() > 0) onOnline();
    return () => {
      window.removeEventListener('etoile-queue', onQueue as EventListener);
      window.removeEventListener('online', onOnline);
      window.removeEventListener('offline', onOffline);
    };
  }, [load]);

  async function toggleTracking() {
    setTrackMsg(null);
    if (tracking) { await stopTracking(); setTracking(false); setTrackMsg('اتوقف التتبع.'); return; }
    const r = await startTracking();
    setTracking(r.ok); setTrackMsg(r.message);
  }

  async function syncNow() {
    setSyncing(true); setError(null);
    const r = await flush();
    setSyncing(false); setQueued(r.left);
    if (r.sent) setInfo(`اتزامن ${r.sent} عملية.`);
    if (r.left) setInfo(`لسه ${r.left} عملية مستنية الشبكة.`);
    await load();
  }

  useEffect(() => {
    (async () => {
      if (!supabase) return;
      const { data } = await supabase.from('return_reasons').select('id, name').eq('is_active', true).order('name');
      setReasons((data as { id: string; name: string }[]) ?? []);
      const { data: rs } = await supabase.from('returns')
        .select('id, product_name, quantity, status, place_name')
        .order('recorded_at', { ascending: false }).limit(10);
      setMyReturns((rs as { id: string; product_name: string; quantity: number; status: string; place_name: string | null }[]) ?? []);
    })();
  }, []);

  const lastStage = day?.stages?.length ? day.stages[day.stages.length - 1].stage : '';
  const nextStage = NEXT[lastStage] ?? null;

  async function run(label: string, fn: () => Promise<void>) {
    setBusy(label); setError(null); setInfo(null);
    try { await fn(); await load(); } catch (e) { setError(e instanceof Error ? e.message : friendly(String(e))); }
    setBusy(null);
  }

  async function arrive() {
    await run('arrive', async () => {
      const fix = await getFix();
      const r = await call('record_arrival', {
        p_warehouse_id: day!.warehouse!.id, p_lat: fix.lat, p_lng: fix.lng,
        p_accuracy: fix.accuracy, p_device_time: fix.at.toISOString(), p_client_event_id: crypto.randomUUID(),
      }, 'تسجيل الوصول');
      if (r.error) throw new Error(friendly(r.error));
      setInfo(r.queued ? 'مفيش شبكة: اتسجل وصولك على الموبايل وهيتزامن أول ما النت يرجع.' : 'اتسجل وصولك المخزن.');
      setQueued(pendingCount());
    });
  }

  async function stage(stageName: string) {
    await run(stageName, async () => {
      let lat: number | null = null, lng: number | null = null, acc: number | null = null;
      const wh = day!.warehouse;
      // Stages inside the warehouse (vehicle in, loading, locking) are recorded with or without a GPS fix.
      // Departure and the return to the warehouse are location-checked, so they need one.
      const needsFix = stageName === 'departure' || stageName === 'return_to_warehouse';
      if (wh?.lat && wh?.lng) {
        try {
          const fix = await getFix(needsFix ? 15000 : 6000);
          lat = fix.lat; lng = fix.lng; acc = fix.accuracy;
          if (stageName === 'departure') {
            const d = distanceM(fix.lat, fix.lng, wh.lat, wh.lng);
            if (d < wh.departure_distance_m) {
              throw new Error(`لسه قريب من المخزن (${Math.round(d)} متر). لازم تبعد ${wh.departure_distance_m} متر على الأقل.`);
            }
          }
        } catch (e) {
          if (needsFix) throw e;
          // no fix available: keep the stage, it will be marked as recorded without a location
        }
      }
      const r = await call('record_stage', {
        p_trip_id: day!.trip!.id, p_stage: stageName, p_lat: lat, p_lng: lng,
        p_accuracy: acc, p_device_time: new Date().toISOString(), p_client_event_id: crypto.randomUUID(), p_note: null,
      }, STAGE_AR[stageName] ?? stageName);
      if (r.error) throw new Error(friendly(r.error));
      setInfo(r.queued ? 'مفيش شبكة: الخطوة اتسجلت على الموبايل وهتتزامن.' : `اتسجل: ${STAGE_AR[stageName] ?? stageName}`);
      setQueued(pendingCount());
    });
  }

  async function arrived(dest: Dest) {
    await run(dest.id, async () => {
      const fix = await getFix();
      const r = await call('record_destination_arrival', {
        p_trip_destination_id: dest.id, p_lat: fix.lat, p_lng: fix.lng,
        p_accuracy: fix.accuracy, p_device_time: fix.at.toISOString(),
      }, `وصول ${dest.name}`);
      if (r.error) throw new Error(friendly(r.error));
      setInfo(r.queued ? 'مفيش شبكة: وصول الوجهة اتسجل على الموبايل.' : `اتسجل وصولك ${dest.name}.`);
      setQueued(pendingCount());
    });
  }

  async function skip() {
    if (!skipFor || !skipReason.trim()) { setError('اكتب سبب التخطي.'); return; }
    await run('skip', async () => {
      const r = await call('skip_destination', { p_trip_destination: skipFor, p_reason: skipReason.trim() }, 'تخطي وجهة');
      if (r.error) throw new Error(friendly(r.error));
      setSkipFor(null); setSkipReason(''); setInfo('اتسجل تخطي الوجهة بالسبب.');
    });
  }

  async function saveReturn(dest: Dest) {
    if (!ret.product.trim()) { setError('اكتب اسم الصنف.'); return; }
    await run(`ret-${dest.id}`, async () => {
      const r = await call('record_return', {
        p_trip_destination: dest.id, p_product: ret.product.trim(), p_qty: Number(ret.qty || 1),
        p_reason: ret.reason || null, p_note: ret.note.trim() || null, p_return_type: 'partial',
        p_client_event_id: crypto.randomUUID(),
      }, `مرتجع ${ret.product.trim()}`);
      if (r.error) throw new Error(friendly(r.error));
      setQueued(pendingCount());
      setRetFor(null); setRet({ product: '', qty: '1', reason: '', note: '' });
      const { data: rs } = await supabase!.from('returns')
        .select('id, product_name, quantity, status, place_name')
        .order('recorded_at', { ascending: false }).limit(10);
      setMyReturns((rs as { id: string; product_name: string; quantity: number; status: string; place_name: string | null }[]) ?? []);
      setInfo('اتسجل المرتجع، ومحتاج موافقة المدير.');
    });
  }

  if (!day) return <div className="et-empty">جارٍ التحميل…</div>;
  if (!day.rep) return <div className="et-empty">الحساب ده مش مربوط بمندوب نشط. كلم المدير.</div>;

  const state = day.trip?.work_state ?? 'not_started';
  const pendingDests = day.destinations.filter((d) => d.status === 'planned');

  return (
    <div>
      <div className="et-top">
        <b>إدارة مواسم إيتوال</b>
        <div className="et-row" style={{ gap: 8 }}>
          <PasswordChange />
          <button className="et-btn-ghost" onClick={() => supabase?.auth.signOut()}>خروج</button>
        </div>
      </div>
      <div className="et-wrap et-grid">
        <div className="et-card">
          <h1 className="et-h1">{day.rep.full_name}</h1>
          <p className="et-sub">كود {day.rep.code ?? '—'} · {day.season?.name ?? '—'}</p>
          <div className="et-row" style={{ marginTop: 10, gap: 6, flexWrap: 'wrap' }}>
            <span className={`et-chip ${online ? 'ok' : 'warn'}`}>{online ? 'متصل' : 'مفيش شبكة'}</span>
            <button className={`et-chip ${tracking ? 'ok' : ''}`} style={{ cursor: 'pointer' }} onClick={toggleTracking}>
              {tracking ? 'التتبع شغال — إيقاف' : 'شغّل تتبع الموقع'}
            </button>
            {!isNative() && <span className="et-muted" style={{ fontSize: 11 }}>التتبع في الخلفية بيشتغل من تطبيق الأندرويد</span>}
            {queued > 0 && (
              <button className="et-chip warn" onClick={syncNow} disabled={syncing || !online} style={{ cursor: 'pointer' }}>
                {syncing ? 'بيتزامن…' : `${queued} عملية مستنية المزامنة`}
              </button>
            )}
            <span className={`et-chip ${state === 'day_closed' ? '' : 'ok'}`}>{STATE_AR[state] ?? state}</span>
            <span className="et-chip">وجهات {day.destinations.length}/{day.rep.max_destinations}</span>
            <span className="et-chip">مرتجعات {day.returns_count}</span>
          </div>

          {day.schedule ? (
            <div className="et-note">
              ميعاد اليوم <b>{day.schedule.required_arrival_at.slice(0, 5)}</b> · سماح {day.schedule.grace_minutes} دقيقة
              {day.visit?.late_minutes ? ` · تأخير ${day.visit.late_minutes} دقيقة` : day.visit ? ' · في الميعاد' : ''}
            </div>
          ) : (
            <div className="et-note">المدير لسه محددش ميعاد النهاردة.</div>
          )}

          {trackMsg && <div className="et-note">{trackMsg}</div>}
          {error && <div className="et-err">{error}</div>}
          {info && <div className="et-note">{info}</div>}

          {!day.visit && (
            <button className="et-btn" disabled={busy !== null || !day.warehouse} onClick={arrive}>
              {busy === 'arrive' ? 'بيتسجل…' : `وصلت: ${day.warehouse?.name ?? 'المخزن'}`}
            </button>
          )}

          {day.visit && nextStage && (
            <button className="et-btn" disabled={busy !== null} onClick={() => stage(nextStage)}>
              {busy === nextStage ? 'بيتسجل…' : STAGE_AR[nextStage]}
            </button>
          )}

          {day.visit && !nextStage && <div className="et-note">خلصت كل خطوات اليوم.</div>}
        </div>

        <div className="et-card">
          <h2 className="et-h1" style={{ fontSize: 17 }}>مرتجعاتي</h2>
          {myReturns.length === 0 && <div className="et-empty">مفيش مرتجعات مسجلة.</div>}
          {myReturns.map((r) => (
            <div key={r.id} className="et-row" style={{ justifyContent: 'space-between', padding: '6px 0', borderBottom: '1px solid var(--line)' }}>
              <div>
                <div>{r.product_name} · {Number(r.quantity)}</div>
                <div className="et-muted">{r.place_name ?? '—'}</div>
              </div>
              <span className={`et-chip ${r.status === 'approved' ? 'ok' : r.status === 'rejected' ? 'warn' : ''}`}>
                {r.status === 'approved' ? 'مقبول' : r.status === 'rejected' ? 'مرفوض' : 'منتظر'}
              </span>
            </div>
          ))}
        </div>

        <div className="et-card">
          <h2 className="et-h1" style={{ fontSize: 17 }}>الوجهات</h2>
          {day.destinations.length === 0 && <div className="et-empty">المدير لسه مخصصش وجهات.</div>}
          {day.destinations.map((d) => (
            <div key={d.id} style={{ padding: '9px 0', borderBottom: '1px solid var(--line)' }}>
              <div className="et-row" style={{ justifyContent: 'space-between' }}>
                <div>
                  <div>{d.seq}. {d.name}</div>
                  <div className="et-muted">
                    {d.status === 'arrived' ? 'تم الوصول' : d.status === 'skipped' ? 'متخطاة' : 'لم تُزر'}
                  </div>
                </div>
                {d.status === 'planned' && (
                  <div className="et-row" style={{ gap: 6 }}>
                    <button className="et-btn-ghost" disabled={busy !== null} onClick={() => arrived(d)}>
                      {busy === d.id ? '…' : 'وصلت'}
                    </button>
                    <button className="et-btn-ghost" onClick={() => { setSkipFor(d.id); setSkipReason(''); }}>تخطي</button>
                  </div>
                )}
                {d.status !== 'skipped' && (
                  <button className="et-btn-ghost" disabled={busy !== null}
                          onClick={() => { setRetFor(retFor === d.id ? null : d.id); setError(null); }}>
                    تسجيل مرتجع
                  </button>
                )}
              </div>
              {retFor === d.id && (
                <div style={{ marginTop: 8 }}>
                  <input className="et-input" placeholder="اسم الصنف" value={ret.product}
                         onChange={(e) => setRet({ ...ret, product: e.target.value })} />
                  <div className="et-row" style={{ gap: 8, marginTop: 8 }}>
                    <input className="et-input" type="number" min={1} placeholder="الكمية" style={{ maxWidth: 100 }}
                           value={ret.qty} onChange={(e) => setRet({ ...ret, qty: e.target.value })} />
                    <select className="et-input" value={ret.reason} onChange={(e) => setRet({ ...ret, reason: e.target.value })}>
                      <option value="">— سبب المرتجع —</option>
                      {reasons.map((r) => <option key={r.id} value={r.id}>{r.name}</option>)}
                    </select>
                  </div>
                  <input className="et-input" placeholder="ملاحظة (اختياري)" value={ret.note}
                         onChange={(e) => setRet({ ...ret, note: e.target.value })} />
                  <button className="et-btn" disabled={busy !== null} onClick={() => saveReturn(d)}>
                    {busy === `ret-${d.id}` ? 'بيتسجل…' : 'حفظ المرتجع'}
                  </button>
                </div>
              )}
              {skipFor === d.id && (
                <div style={{ marginTop: 8 }}>
                  <input className="et-input" placeholder="سبب التخطي" value={skipReason}
                         onChange={(e) => setSkipReason(e.target.value)} />
                  <button className="et-btn" onClick={skip}>تأكيد التخطي</button>
                </div>
              )}
            </div>
          ))}
        </div>
      </div>
    </div>
  );
}
