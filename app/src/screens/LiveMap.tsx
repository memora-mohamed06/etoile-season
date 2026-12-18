import { useCallback, useEffect, useRef, useState } from 'react';
import * as L from 'leaflet';
import 'leaflet/dist/leaflet.css';
import { supabase } from '../supabase';
import { friendly } from '../errors';

type Warehouse = { id: string; name: string; code: string | null; lat: number | null; lng: number | null; radius_m: number | null };
type Destination = { id: string; name: string; address: string | null; lat: number; lng: number; radius_m: number | null };
type NextDest = { name: string; lat: number | null; lng: number | null; seq: number; status: string } | null;

type Rep = {
  rep_id: string; full_name: string; code: string | null; phone: string | null;
  warehouse_id: string | null; trip_id: string | null; work_state: string;
  arrived_at: string | null; late_minutes: number | null; scheduled_at: string | null;
  departed_at: string | null; returned_at: string | null; plate_no: string | null;
  last_lat: number | null; last_lng: number | null; last_at: string | null;
  last_accuracy_m: number | null; battery_pct: number | null; age_seconds: number | null;
  points_today: number; distance_m_today: number;
  destinations_done: number; destinations_total: number; next_destination: NextDest;
};

type Live = {
  season: { id: string; name: string; status: string } | null;
  date: string;
  settings: { point_interval_seconds: number; min_accuracy_m: number };
  warehouses: Warehouse[];
  destinations: Destination[];
  reps: Rep[];
};

type Route = {
  trip_id: string; rep_id: string; work_date: string;
  points: { t: string; lat: number; lng: number; acc: number | null; speed: number | null }[];
  events: { stage: string; t: string; lat: number | null; lng: number | null }[];
};

const STATE_AR: Record<string, string> = {
  not_started: 'لم يبدأ العمل', arrived_warehouse: 'وصل المخزن', vehicle_in: 'السيارة داخل المخزن',
  loading: 'تحت التحميل', load_done: 'انتهى التحميل', locked: 'العربية مقفولة',
  departed: 'غادر المخزن', en_route: 'في الطريق', at_destination: 'وصل الوجهة',
  all_destinations_done: 'أنهى الوجهات', back_at_warehouse: 'عاد للمخزن', day_closed: 'انتهى يومه',
};

const STAGE_AR: Record<string, string> = {
  vehicle_in: 'دخول العربية', load_start: 'بداية التحميل', load_end: 'نهاية التحميل',
  vehicle_lock: 'قفل العربية', departure: 'المغادرة', return_to_warehouse: 'العودة للمخزن', day_closed: 'إنهاء اليوم',
};

const MOVING = ['departed', 'en_route', 'at_destination', 'all_destinations_done'];

function ago(sec: number | null): string {
  if (sec === null || sec === undefined) return 'مفيش قراءة';
  if (sec < 90) return 'دلوقتي';
  if (sec < 3600) return `${Math.round(sec / 60)} دقيقة`;
  if (sec < 86400) return `${Math.round(sec / 3600)} ساعة`;
  return `${Math.round(sec / 86400)} يوم`;
}

function km(m: number): string {
  return m >= 1000 ? `${(m / 1000).toFixed(1)} كم` : `${Math.round(m)} م`;
}

function color(rep: Rep, staleAfter: number): string {
  if (rep.work_state === 'day_closed' || rep.work_state === 'back_at_warehouse') return '#1d6b33';
  if (rep.last_at && rep.age_seconds !== null && MOVING.includes(rep.work_state) && rep.age_seconds > staleAfter) return '#8d2a2a';
  if (rep.work_state === 'not_started') return '#8a8a8f';
  if (['vehicle_in', 'loading', 'load_done', 'locked', 'arrived_warehouse'].includes(rep.work_state)) return '#855600';
  return '#1f4f8a';
}

export default function LiveMap({ version = 0, seasonId = null }: { version?: number; seasonId?: string | null }) {
  const [data, setData] = useState<Live | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [selected, setSelected] = useState<string | null>(null);
  const [route, setRoute] = useState<Route | null>(null);
  const [routeBusy, setRouteBusy] = useState(false);
  const [stamp, setStamp] = useState<string | null>(null);
  const [auto, setAuto] = useState(true);
  const [mapReady, setMapReady] = useState(0);

  const boxRef = useRef<HTMLDivElement | null>(null);
  const mapRef = useRef<L.Map | null>(null);
  const layerRef = useRef<L.LayerGroup | null>(null);
  const routeRef = useRef<L.LayerGroup | null>(null);
  const didFit = useRef(false);

  async function load() {
    if (!supabase || !seasonId) { setData(null); return; }
    const { data: d, error } = await supabase.rpc('live_map', { p_season: seasonId });
    if (error) { setError(friendly(error.message)); return; }
    setError(null);
    setData(d as Live);
    setStamp(new Date().toLocaleTimeString('ar-EG', { hour: '2-digit', minute: '2-digit' }));
  }

  useEffect(() => { load(); }, [version, seasonId]);

  useEffect(() => {
    if (!auto) return;
    const id = window.setInterval(load, 30000);
    return () => window.clearInterval(id);
  }, [auto, seasonId, version]);

  // الخريطة بتتعمل أول ما الحاوية تظهر فعلًا (الشاشة بترسم مؤشر التحميل قبل البيانات)
  const attachMap = useCallback((node: HTMLDivElement | null) => {
    boxRef.current = node;
    if (node && !mapRef.current) {
      let map: L.Map;
      try {
        map = L.map(node, { zoomControl: true, attributionControl: true }).setView([30.0444, 31.2357], 11);
      } catch (e) {
        setError('الخريطة مش قادرة تبدأ في المتصفح ده: ' + (e instanceof Error ? e.message : String(e)));
        return;
      }
      L.tileLayer('https://tile.openstreetmap.org/{z}/{x}/{y}.png', {
        maxZoom: 19,
        attribution: '© OpenStreetMap',
      }).addTo(map);
      layerRef.current = L.layerGroup().addTo(map);
      routeRef.current = L.layerGroup().addTo(map);
      mapRef.current = map;
      didFit.current = false;
      window.setTimeout(() => { map.invalidateSize(); setMapReady((n) => n + 1); }, 60);
    } else if (!node && mapRef.current) {
      mapRef.current.remove();
      mapRef.current = null; layerRef.current = null; routeRef.current = null;
    }
  }, []);

  // رسم العلامات
  useEffect(() => {
    const map = mapRef.current; const layer = layerRef.current;
    if (!map || !layer || !data) return;
    layer.clearLayers();
    const bounds: L.LatLngExpression[] = [];
    const staleAfter = Math.max(300, data.settings.point_interval_seconds * 5);

    for (const w of data.warehouses) {
      if (w.lat === null || w.lng === null) continue;
      bounds.push([w.lat, w.lng]);
      L.circleMarker([w.lat, w.lng], { radius: 9, color: '#1f1a12', weight: 2, fillColor: '#e8d9b0', fillOpacity: 1 })
        .bindPopup(`<b>${w.name}</b><br/>مخزن${w.code ? ' — ' + w.code : ''}`).addTo(layer);
      if (w.radius_m) {
        L.circle([w.lat, w.lng], { radius: w.radius_m, color: '#1f1a12', weight: 1, opacity: 0.35, fillOpacity: 0.06 }).addTo(layer);
      }
    }

    for (const d of data.destinations) {
      bounds.push([d.lat, d.lng]);
      L.circleMarker([d.lat, d.lng], { radius: 6, color: '#5d4715', weight: 1, fillColor: '#fff8e6', fillOpacity: 1 })
        .bindPopup(`<b>${d.name}</b>${d.address ? '<br/>' + d.address : ''}`).addTo(layer);
      if (d.radius_m) {
        L.circle([d.lat, d.lng], { radius: d.radius_m, color: '#8a6a25', weight: 1, opacity: 0.4, fillOpacity: 0.05 }).addTo(layer);
      }
    }

    for (const r of data.reps) {
      if (r.last_lat === null || r.last_lng === null) continue;
      bounds.push([r.last_lat, r.last_lng]);
      const c = color(r, staleAfter);
      L.circleMarker([r.last_lat, r.last_lng], { radius: 10, color: '#fff', weight: 2, fillColor: c, fillOpacity: 1 })
        .bindPopup(
          `<b>${r.full_name}</b> — ${r.code ?? 'بدون كود'}<br/>` +
          `${STATE_AR[r.work_state] ?? r.work_state}<br/>` +
          `آخر تحديث: ${ago(r.age_seconds)}<br/>` +
          `وجهات: ${r.destinations_done}/${r.destinations_total}` +
          (r.next_destination ? `<br/>الجاية: ${r.next_destination.name}` : '')
        )
        .on('click', () => setSelected(r.rep_id))
        .addTo(layer);
    }

    if (bounds.length && !didFit.current) {
      map.fitBounds(L.latLngBounds(bounds).pad(0.25), { maxZoom: 15 });
      didFit.current = true;
    }
    map.invalidateSize();
  }, [data, mapReady]);

  // خط السير للمندوب المختار
  useEffect(() => {
    const layer = routeRef.current;
    if (!layer) return;
    layer.clearLayers();
    setRoute(null);
    const rep = data?.reps.find((r) => r.rep_id === selected);
    if (!rep || !rep.trip_id) return;
    let cancelled = false;
    setRouteBusy(true);
    (async () => {
      if (!supabase) return;
      const { data: r, error } = await supabase.rpc('rep_route', { p_trip: rep.trip_id });
      if (cancelled) return;
      setRouteBusy(false);
      if (error) { setError(friendly(error.message)); return; }
      const rr = r as Route;
      setRoute(rr);
      if (rr.points.length > 1) {
        L.polyline(rr.points.map((p) => [p.lat, p.lng] as L.LatLngTuple), { color: '#1f4f8a', weight: 3, opacity: 0.8 }).addTo(layer);
      }
      for (const e of rr.events) {
        if (e.lat === null || e.lng === null) continue;
        L.circleMarker([e.lat, e.lng], { radius: 4, color: '#8a6a25', weight: 1, fillColor: '#fff', fillOpacity: 1 })
          .bindPopup(`${STAGE_AR[e.stage] ?? e.stage} — ${new Date(e.t).toLocaleTimeString('ar-EG', { hour: '2-digit', minute: '2-digit' })}`)
          .addTo(layer);
      }
    })();
    return () => { cancelled = true; };
  }, [selected, data]);

  if (!seasonId) return <div className="et-card"><div className="et-empty">اختار موسم من فوق.</div></div>;
  if (error) return <div className="et-card"><div className="et-err">{error}</div></div>;
  if (!data) return <div className="et-empty">جارٍ التحميل…</div>;
  if (!data.season) return <div className="et-card"><div className="et-empty">اختار موسم من فوق.</div></div>;

  const plotted = data.reps.filter((r) => r.last_lat !== null).length;
  const withCoords = data.warehouses.filter((w) => w.lat !== null).length;
  const rep = data.reps.find((r) => r.rep_id === selected) ?? null;

  return (
    <div>
      <div className="et-card" style={{ marginBottom: 12 }}>
        <div className="et-row" style={{ justifyContent: 'space-between' }}>
          <div>
            <h1 className="et-h1">الخريطة الحية</h1>
            <p className="et-sub">
              {data.season.name} · {plotted} مندوب على الخريطة من {data.reps.length}
              {stamp ? ` · آخر تحديث ${stamp}` : ''}
            </p>
          </div>
          <div className="et-row" style={{ gap: 8 }}>
            <label className="et-muted" style={{ display: 'flex', alignItems: 'center', gap: 6 }}>
              <input type="checkbox" checked={auto} onChange={(e) => setAuto(e.target.checked)} />
              تحديث كل ٣٠ ثانية
            </label>
            <button className="et-btn-ghost" onClick={load}>تحديث</button>
          </div>
        </div>
      </div>

      {withCoords === 0 && (
        <div className="et-note" style={{ marginBottom: 12 }}>
          مفيش مخزن بإحداثيات في الموسم ده. ضيف إحداثيات المخزن من الإعدادات، والخريطة هتتمركز عليه.
        </div>
      )}

      <div className="et-card" style={{ padding: 0, overflow: 'hidden', marginBottom: 12 }}>
        <div ref={attachMap} style={{ height: 460, width: '100%', direction: 'ltr' }} />
      </div>

      <div className="et-card">
        <div className="et-row" style={{ justifyContent: 'space-between' }}>
          <b>المناديب</b>
          <span className="et-muted">اضغط على مندوب تشوف خط سيره ومراحله</span>
        </div>
        <div style={{ marginTop: 8 }}>
          {data.reps.length === 0 && <div className="et-empty">مفيش مناديب نشطين في الموسم ده.</div>}
          {data.reps.map((r) => (
            <button
              key={r.rep_id}
              onClick={() => setSelected(r.rep_id === selected ? null : r.rep_id)}
              style={{
                display: 'block', width: '100%', textAlign: 'right', background: r.rep_id === selected ? '#f3ecd9' : '#fff',
                border: '1px solid var(--line)', borderRadius: 10, padding: '9px 11px', marginBottom: 7,
              }}
            >
              <div className="et-row" style={{ justifyContent: 'space-between' }}>
                <span>
                  <b>{r.full_name}</b> <span className="et-muted">{r.code ?? 'بدون كود'}</span>
                  {r.plate_no ? <span className="et-muted"> · عربية {r.plate_no}</span> : null}
                </span>
                <span className="et-chip">{STATE_AR[r.work_state] ?? r.work_state}</span>
              </div>
              <div className="et-muted" style={{ marginTop: 2 }}>
                {r.last_at ? `آخر إشارة ${ago(r.age_seconds)}` : 'مفيش إشارة GPS لسه'}
                {r.last_accuracy_m ? ` · دقة ±${Math.round(r.last_accuracy_m)} م` : ''}
                {r.battery_pct !== null ? ` · بطارية ${r.battery_pct}%` : ''}
                {` · وجهات ${r.destinations_done}/${r.destinations_total}`}
                {r.distance_m_today ? ` · مشي ${km(r.distance_m_today)}` : ''}
                {r.next_destination ? ` · الجاية: ${r.next_destination.name}` : ''}
              </div>
            </button>
          ))}
        </div>
      </div>

      {rep && (
        <div className="et-card" style={{ marginTop: 12 }}>
          <div className="et-row" style={{ justifyContent: 'space-between' }}>
            <b>خط سير {rep.full_name}</b>
            <button className="et-btn-ghost" onClick={() => setSelected(null)}>إغلاق</button>
          </div>
          {routeBusy && <div className="et-muted" style={{ marginTop: 8 }}>جارٍ تحميل النقاط…</div>}
          {!routeBusy && route && route.points.length === 0 && (
            <div className="et-note" style={{ marginTop: 8 }}>
              مفيش نقاط GPS مسجلة للرحلة دي. النقاط بتتسجل من تطبيق المندوب لما التتبع يشتغل
              (كل {data.settings.point_interval_seconds} ثانية، وأقل دقة مقبولة ±{data.settings.min_accuracy_m} م).
            </div>
          )}
          {route && route.points.length > 0 && (
            <div className="et-muted" style={{ marginTop: 8 }}>
              {route.points.length} نقطة · من {new Date(route.points[0].t).toLocaleTimeString('ar-EG', { hour: '2-digit', minute: '2-digit' })}
              {' '}إلى {new Date(route.points[route.points.length - 1].t).toLocaleTimeString('ar-EG', { hour: '2-digit', minute: '2-digit' })}
            </div>
          )}
          {route && route.events.length > 0 && (
            <div className="et-row" style={{ gap: 6, marginTop: 8 }}>
              {route.events.map((e, i) => (
                <span key={i} className="et-chip">
                  {STAGE_AR[e.stage] ?? e.stage} — {new Date(e.t).toLocaleTimeString('ar-EG', { hour: '2-digit', minute: '2-digit' })}
                </span>
              ))}
            </div>
          )}
        </div>
      )}

      <div className="et-note" style={{ marginTop: 12 }}>
        الخريطة بتحمّل صور الشوارع من OpenStreetMap، فمحتاجة إنترنت. النقاط والبيانات نفسها من قاعدة بيانات النظام،
        والمسافات محسوبة من النقاط المسجلة فعليًا. لو الشاشة قفلت في تطبيق المندوب، التتبع الخلفي بيكمل في نسخة أندرويد فقط،
        أما المتصفح فيسجل النقاط طول ما الصفحة مفتوحة.
      </div>
    </div>
  );
}
