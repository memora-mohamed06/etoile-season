import { useEffect, useState } from 'react';
import { supabase } from '../supabase';
import { friendly } from '../errors';

type Warehouse = {
  id: string; name: string; code: string | null; address: string | null;
  lat: number | null; lng: number | null; geofence_radius_m: number; departure_distance_m: number;
};
type Destination = { id: string; name: string; address: string | null; lat: number | null; lng: number | null; radius_m: number };
type Vehicle = { id: string; plate_no: string; capacity_units: number | null; rep_id: string | null };
type Rep = { id: string; full_name: string };

const DUE_KEYS: { key: string; label: string }[] = [
  { key: 'dues.local_trip', label: 'سعر الرحلة المحلية' },
  { key: 'dues.travel_trip', label: 'سعر رحلة السفر' },
  { key: 'dues.base_hours', label: 'ساعات العمل الأساسية' },
  { key: 'dues.overtime_hour', label: 'سعر ساعة الإضافي' },
  { key: 'gps.min_accuracy_m', label: 'أقصى دقة GPS مقبولة (متر)' },
];

export default function Settings({ version = 0, seasonId = null }: { version?: number; seasonId?: string | null }) {
  const [wh, setWh] = useState<Warehouse[]>([]);
  const [dest, setDest] = useState<Destination[]>([]);
  const [veh, setVeh] = useState<Vehicle[]>([]);
  const [reps, setReps] = useState<Rep[]>([]);
  const [settings, setSettings] = useState<Record<string, unknown>>({});
  const [error, setError] = useState<string | null>(null);
  const [saved, setSaved] = useState<string | null>(null);
  const [whDraft, setWhDraft] = useState({ name: '', code: '', lat: '', lng: '', geofence: '150', departure: '500' });
  const [destDraft, setDestDraft] = useState({ name: '', address: '', lat: '', lng: '', radius: '120' });
  const [showWh, setShowWh] = useState(false);
  const [showDest, setShowDest] = useState(false);

  async function load() {
    if (!supabase || !seasonId) { setWh([]); setDest([]); setVeh([]); return; }
    const { data: w } = await supabase.from('warehouses').select('*').eq('season_id', seasonId).order('name');
    setWh((w as Warehouse[]) ?? []);
    const { data: d } = await supabase.from('destinations').select('*').eq('season_id', seasonId).order('name');
    setDest((d as Destination[]) ?? []);
    const { data: v } = await supabase.from('vehicles').select('id, plate_no, capacity_units, rep_id').eq('season_id', seasonId);
    setVeh((v as Vehicle[]) ?? []);
    const { data: r } = await supabase.from('reps').select('id, full_name').eq('season_id', seasonId).eq('status', 'active');
    setReps((r as Rep[]) ?? []);
    const { data: s } = await supabase.rpc('settings_list', { p_season: seasonId });
    setSettings((s as Record<string, unknown>) ?? {});
  }

  useEffect(() => { load(); }, [version, seasonId]);

  async function saveSetting(key: string, value: string) {
    if (!supabase || !seasonId) return;
    setError(null); setSaved(null);
    const num = Number(value);
    if (Number.isNaN(num) || num < 0) { setError('اكتب رقم صحيح أكبر من أو يساوي صفر.'); return; }
    const { error } = await supabase.rpc('set_setting', { p_season: seasonId, p_key: key, p_value: num });
    if (error) { setError(friendly(error.message)); return; }
    setSaved(key); await load();
  }

  async function addWarehouse() {
    if (!supabase || !seasonId) return;
    setError(null);
    if (!whDraft.name.trim()) { setError('اسم المخزن مطلوب.'); return; }
    const lat = whDraft.lat ? Number(whDraft.lat) : null;
    const lng = whDraft.lng ? Number(whDraft.lng) : null;
    const { error } = await supabase.rpc('save_warehouse', {
      p_id: null, p_season: seasonId, p_name: whDraft.name.trim(), p_code: whDraft.code.trim() || null,
      p_address: null, p_lat: lat, p_lng: lng,
      p_geofence: Number(whDraft.geofence || 150), p_departure: Number(whDraft.departure || 500),
    });
    if (error) { setError(friendly(error.message)); return; }
    setWhDraft({ name: '', code: '', lat: '', lng: '', geofence: '150', departure: '500' });
    setShowWh(false); await load();
  }

  async function addDestination() {
    if (!supabase || !seasonId) return;
    setError(null);
    if (!destDraft.name.trim()) { setError('اسم الوجهة مطلوب.'); return; }
    const { error } = await supabase.rpc('save_destination', {
      p_id: null, p_season: seasonId, p_name: destDraft.name.trim(), p_address: destDraft.address.trim() || null,
      p_lat: destDraft.lat ? Number(destDraft.lat) : null, p_lng: destDraft.lng ? Number(destDraft.lng) : null,
      p_radius: Number(destDraft.radius || 120),
    });
    if (error) { setError(friendly(error.message)); return; }
    setDestDraft({ name: '', address: '', lat: '', lng: '', radius: '120' });
    setShowDest(false); await load();
  }

  async function linkVehicle(v: Vehicle, repId: string | null) {
    if (!supabase || !seasonId) return;
    setError(null);
    const { error } = await supabase.rpc('save_vehicle', {
      p_id: v.id, p_season: seasonId, p_plate: v.plate_no, p_capacity: v.capacity_units ?? null, p_rep: repId,
    });
    if (error) { setError(friendly(error.message)); return; }
    await load();
  }

  return (
    <div className="et-grid">
      <div className="et-card">
        <h1 className="et-h1">المخازن</h1>
        <p className="et-sub">النطاق بيحدد مساحة تسجيل الوصول، ومسافة المغادرة بتمنع تسجيل الخروج وإنت لسه عند المخزن.</p>
        {error && <div className="et-err">{error}</div>}
        {wh.map((w) => (
          <div key={w.id} style={{ padding: '8px 0', borderBottom: '1px solid var(--line)' }}>
            <div>{w.name} {w.code ? <span className="et-muted">({w.code})</span> : null}</div>
            <div className="et-muted">{w.lat?.toFixed(5) ?? '—'}, {w.lng?.toFixed(5) ?? '—'} · نطاق {w.geofence_radius_m} م · مغادرة {w.departure_distance_m} م</div>
          </div>
        ))}
        {wh.length === 0 && seasonId && <div className="et-empty">مفيش مخازن في الموسم ده.</div>}
        <button className="et-btn-ghost" style={{ marginTop: 8 }} disabled={!seasonId}
                onClick={() => setShowWh(!showWh)}>{showWh ? 'إلغاء' : 'مخزن جديد'}</button>
        {showWh && (
          <div style={{ marginTop: 8 }}>
            <input className="et-input" placeholder="اسم المخزن" value={whDraft.name}
                   onChange={(e) => setWhDraft({ ...whDraft, name: e.target.value })} />
            <div className="et-row" style={{ gap: 6, marginTop: 6 }}>
              <input className="et-input" placeholder="كود" value={whDraft.code}
                     onChange={(e) => setWhDraft({ ...whDraft, code: e.target.value })} />
              <input className="et-input" placeholder="خط العرض" value={whDraft.lat}
                     onChange={(e) => setWhDraft({ ...whDraft, lat: e.target.value })} />
              <input className="et-input" placeholder="خط الطول" value={whDraft.lng}
                     onChange={(e) => setWhDraft({ ...whDraft, lng: e.target.value })} />
            </div>
            <div className="et-row" style={{ gap: 6, marginTop: 6 }}>
              <input className="et-input" type="number" placeholder="نطاق الوصول (م)" value={whDraft.geofence}
                     onChange={(e) => setWhDraft({ ...whDraft, geofence: e.target.value })} />
              <input className="et-input" type="number" placeholder="مسافة المغادرة (م)" value={whDraft.departure}
                     onChange={(e) => setWhDraft({ ...whDraft, departure: e.target.value })} />
            </div>
            <button className="et-btn" style={{ marginTop: 8 }} onClick={addWarehouse}>حفظ المخزن</button>
          </div>
        )}
      </div>

      <div className="et-card">
        <h2 className="et-h1" style={{ fontSize: 18 }}>أسعار المستحقات</h2>
        <p className="et-sub">الأرقام دي هي اللي بيحسب بها المستحقات. تغييرها بيسري على أي حساب جديد.</p>
        {DUE_KEYS.map((k) => (
          <div key={k.key} className="et-row" style={{ justifyContent: 'space-between', padding: '7px 0', borderBottom: '1px solid var(--line)' }}>
            <span>{k.label}</span>
            <div className="et-row" style={{ gap: 6 }}>
              <input className="et-input" type="number" min={0} style={{ maxWidth: 110 }}
                     defaultValue={String(settings[k.key] ?? '')} key={`${k.key}-${String(settings[k.key])}`}
                     onBlur={(e) => { if (String(settings[k.key] ?? '') !== e.target.value) saveSetting(k.key, e.target.value); }} />
              {saved === k.key && <span className="et-muted" style={{ fontSize: 12 }}>اتحفظ</span>}
            </div>
          </div>
        ))}
      </div>

      <div className="et-card">
        <h2 className="et-h1" style={{ fontSize: 18 }}>الوجهات</h2>
        <p className="et-sub">الوجهات بتتخصص للمندوب لحظة تسجيل وصوله، بعدد ما يحدده المدير في بطاقة المندوب.</p>
        {dest.map((d) => (
          <div key={d.id} style={{ padding: '7px 0', borderBottom: '1px solid var(--line)' }}>
            <div>{d.name}</div>
            <div className="et-muted">{d.address ?? '—'} · نطاق {d.radius_m} م</div>
          </div>
        ))}
        {dest.length === 0 && seasonId && <div className="et-empty">مفيش وجهات في الموسم ده.</div>}
        <button className="et-btn-ghost" style={{ marginTop: 8 }} disabled={!seasonId}
                onClick={() => setShowDest(!showDest)}>{showDest ? 'إلغاء' : 'وجهة جديدة'}</button>
        {showDest && (
          <div style={{ marginTop: 8 }}>
            <input className="et-input" placeholder="اسم الوجهة" value={destDraft.name}
                   onChange={(e) => setDestDraft({ ...destDraft, name: e.target.value })} />
            <input className="et-input" placeholder="العنوان (اختياري)" value={destDraft.address}
                   onChange={(e) => setDestDraft({ ...destDraft, address: e.target.value })} style={{ marginTop: 6 }} />
            <div className="et-row" style={{ gap: 6, marginTop: 6 }}>
              <input className="et-input" placeholder="خط العرض" value={destDraft.lat}
                     onChange={(e) => setDestDraft({ ...destDraft, lat: e.target.value })} />
              <input className="et-input" placeholder="خط الطول" value={destDraft.lng}
                     onChange={(e) => setDestDraft({ ...destDraft, lng: e.target.value })} />
              <input className="et-input" type="number" placeholder="نطاق (م)" value={destDraft.radius}
                     onChange={(e) => setDestDraft({ ...destDraft, radius: e.target.value })} />
            </div>
            <button className="et-btn" style={{ marginTop: 8 }} onClick={addDestination}>حفظ الوجهة</button>
          </div>
        )}
      </div>

      <div className="et-card">
        <h2 className="et-h1" style={{ fontSize: 18 }}>العربيات</h2>
        <p className="et-sub">كل عربية مربوطة بموسم، وتقدر تربطها بمندوب.</p>
        {veh.map((v) => (
          <div key={v.id} className="et-row" style={{ justifyContent: 'space-between', padding: '7px 0', borderBottom: '1px solid var(--line)', flexWrap: 'wrap' }}>
            <div style={{ flex: '1 1 140px' }}>
              <div>{v.plate_no}</div>
              <div className="et-muted">سعة {v.capacity_units ?? '—'}</div>
            </div>
            <select className="et-input" style={{ maxWidth: 200 }} value={v.rep_id ?? ''}
                    onChange={(e) => linkVehicle(v, e.target.value || null)}>
              <option value="">مش مربوطة بمندوب</option>
              {reps.map((r) => <option key={r.id} value={r.id}>{r.full_name}</option>)}
            </select>
          </div>
        ))}
        {veh.length === 0 && seasonId && <div className="et-empty">مفيش عربيات مسجلة في الموسم ده.</div>}
      </div>
    </div>
  );
}
