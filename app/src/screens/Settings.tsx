import { useEffect, useState } from 'react';
import { supabase } from '../supabase';
import { friendly } from '../errors';

type Warehouse = {
  id: string; name: string; code: string | null; address: string | null;
  lat: number | null; lng: number | null; geofence_radius_m: number; departure_distance_m: number;
  is_active: boolean | null;
};
type Destination = { id: string; name: string; address: string | null; lat: number | null; lng: number | null; radius_m: number; is_active: boolean | null };
type Vehicle = { id: string; plate_no: string; capacity_units: number | null; rep_id: string | null; is_active: boolean | null };
type Rep = { id: string; full_name: string };

const DUE_KEYS: { key: string; label: string }[] = [
  { key: 'shift.hours', label: 'مدة الوردية (ساعات من تسجيل الدخول)' },
  { key: 'dues.local_trip', label: 'سعر الرحلة المحلية' },
  { key: 'dues.travel_trip', label: 'سعر رحلة السفر' },
  { key: 'dues.base_hours', label: 'ساعات العمل الأساسية' },
  { key: 'dues.overtime_hour', label: 'سعر ساعة الإضافي' },
  { key: 'gps.min_accuracy_m', label: 'أقصى دقة GPS مقبولة (متر)' },
];

// يستخرج الإحداثيات من نص فيه "lat, lng" أو لينك جوجل مابس
export function parseCoords(text: string): { lat: number; lng: number } | null {
  const s = text.trim();
  if (!s) return null;
  const plain = s.match(/^(-?\d+(?:\.\d+)?)\s*[, ]\s*(-?\d+(?:\.\d+)?)$/);
  if (plain) return { lat: Number(plain[1]), lng: Number(plain[2]) };
  const patterns = [
    /!3d(-?\d+(?:\.\d+)?)!4d(-?\d+(?:\.\d+)?)/,
    /[?&]q=(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)/,
    /[?&]ll=(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)/,
    /\/place\/(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)/,
    /@(-?\d+(?:\.\d+)?),(-?\d+(?:\.\d+)?)/,
  ];
  for (const p of patterns) {
    const m = s.match(p);
    if (m) return { lat: Number(m[1]), lng: Number(m[2]) };
  }
  return null;
}

const emptyWh = { id: '', name: '', code: '', address: '', link: '', lat: '', lng: '', geofence: '150', departure: '500' };
const emptyDest = { id: '', name: '', address: '', link: '', lat: '', lng: '', radius: '120' };
const emptyVeh = { id: '', plate: '', capacity: '', rep: '' };

export default function Settings({ version = 0, seasonId = null }: { version?: number; seasonId?: string | null }) {
  const [wh, setWh] = useState<Warehouse[]>([]);
  const [dest, setDest] = useState<Destination[]>([]);
  const [veh, setVeh] = useState<Vehicle[]>([]);
  const [reps, setReps] = useState<Rep[]>([]);
  const [settings, setSettings] = useState<Record<string, unknown>>({});
  const [error, setError] = useState<string | null>(null);
  const [saved, setSaved] = useState<string | null>(null);
  const [whDraft, setWhDraft] = useState({ ...emptyWh });
  const [destDraft, setDestDraft] = useState({ ...emptyDest });
  const [vehDraft, setVehDraft] = useState({ ...emptyVeh });
  const [showWh, setShowWh] = useState(false);
  const [showDest, setShowDest] = useState(false);
  const [showVeh, setShowVeh] = useState(false);

  async function load() {
    if (!supabase || !seasonId) { setWh([]); setDest([]); setVeh([]); return; }
    const { data: w } = await supabase.from('warehouses').select('*').eq('season_id', seasonId).order('name');
    setWh((w as Warehouse[]) ?? []);
    const { data: d } = await supabase.from('destinations').select('*').eq('season_id', seasonId).order('name');
    setDest((d as Destination[]) ?? []);
    const { data: v } = await supabase.from('vehicles').select('id, plate_no, capacity_units, rep_id, is_active').eq('season_id', seasonId);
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

  function applyLink(kind: 'wh' | 'dest', link: string) {
    const c = parseCoords(link);
    if (!c) { setError('مش عارف أطلع الإحداثيات من النص ده. الصق لينك جوجل مابس أو اكتب "خط العرض, خط الطول".'); return; }
    setError(null);
    if (kind === 'wh') setWhDraft((d) => ({ ...d, link, lat: String(c.lat), lng: String(c.lng) }));
    else setDestDraft((d) => ({ ...d, link, lat: String(c.lat), lng: String(c.lng) }));
  }

  async function saveWarehouse() {
    if (!supabase || !seasonId) return;
    setError(null);
    if (!whDraft.name.trim()) { setError('اسم المخزن مطلوب.'); return; }
    const { error } = await supabase.rpc('save_warehouse', {
      p_id: whDraft.id || null, p_season: seasonId, p_name: whDraft.name.trim(),
      p_code: whDraft.code.trim() || null, p_address: whDraft.address.trim() || null,
      p_lat: whDraft.lat ? Number(whDraft.lat) : null, p_lng: whDraft.lng ? Number(whDraft.lng) : null,
      p_geofence: Number(whDraft.geofence || 150), p_departure: Number(whDraft.departure || 500),
    });
    if (error) { setError(friendly(error.message)); return; }
    setWhDraft({ ...emptyWh }); setShowWh(false); await load();
  }

  async function removeWarehouse(w: Warehouse) {
    if (!supabase) return;
    if (!confirm(`حذف المخزن "${w.name}"؟ لو عليه بيانات قديمة هيتم إيقافه بدل حذفه.`)) return;
    const { data, error } = await supabase.rpc('delete_warehouse', { p_id: w.id });
    if (error) { setError(friendly(error.message)); return; }
    setSaved(`تم ${data === 'archived' ? 'إيقاف' : 'حذف'} المخزن`); await load();
  }

  async function saveDestination() {
    if (!supabase || !seasonId) return;
    setError(null);
    if (!destDraft.name.trim()) { setError('اسم الوجهة مطلوب.'); return; }
    const { error } = await supabase.rpc('save_destination', {
      p_id: destDraft.id || null, p_season: seasonId, p_name: destDraft.name.trim(),
      p_address: destDraft.address.trim() || null,
      p_lat: destDraft.lat ? Number(destDraft.lat) : null, p_lng: destDraft.lng ? Number(destDraft.lng) : null,
      p_radius: Number(destDraft.radius || 120),
    });
    if (error) { setError(friendly(error.message)); return; }
    setDestDraft({ ...emptyDest }); setShowDest(false); await load();
  }

  async function removeDestination(d: Destination) {
    if (!supabase) return;
    if (!confirm(`حذف الوجهة "${d.name}"؟ لو مستخدمة في رحلات هتتم إيقافها بدل حذفها.`)) return;
    const { data, error } = await supabase.rpc('delete_destination', { p_id: d.id });
    if (error) { setError(friendly(error.message)); return; }
    setSaved(`تم ${data === 'archived' ? 'إيقاف' : 'حذف'} الوجهة`); await load();
  }

  async function saveVehicle() {
    if (!supabase || !seasonId) return;
    setError(null);
    if (!vehDraft.plate.trim()) { setError('رقم اللوحة مطلوب.'); return; }
    const { error } = await supabase.rpc('save_vehicle', {
      p_id: vehDraft.id || null, p_season: seasonId, p_plate: vehDraft.plate.trim(),
      p_capacity: vehDraft.capacity ? Number(vehDraft.capacity) : null,
      p_rep: vehDraft.rep || null,
    });
    if (error) { setError(friendly(error.message)); return; }
    setVehDraft({ ...emptyVeh }); setShowVeh(false); await load();
  }

  async function removeVehicle(v: Vehicle) {
    if (!supabase) return;
    if (!confirm(`حذف العربية "${v.plate_no}"؟ لو مستخدمة في رحلات هتتم إيقافها بدل حذفها.`)) return;
    const { data, error } = await supabase.rpc('delete_vehicle', { p_id: v.id });
    if (error) { setError(friendly(error.message)); return; }
    setSaved(`تم ${data === 'archived' ? 'إيقاف' : 'حذف'} العربية`); await load();
  }

  return (
    <div className="et-grid">
      <div className="et-card">
        <h1 className="et-h1">المخازن</h1>
        <p className="et-sub">الصق لينك المكان من جوجل مابس وهو هياخد الإحداثيات لوحده. النطاق بيحدد مساحة تسجيل الوصول، ومسافة المغادرة بتمنع تسجيل الخروج وإنت لسه عند المخزن.</p>
        {error && <div className="et-err">{error}</div>}
        {saved && <div className="et-muted" style={{ marginBottom: 6 }}>{saved}</div>}
        {wh.map((w) => (
          <div key={w.id} style={{ padding: '8px 0', borderBottom: '1px solid var(--line)' }}>
            <div className="et-row" style={{ justifyContent: 'space-between', gap: 6, flexWrap: 'wrap' }}>
              <div>
                <div>{w.name} {w.code ? <span className="et-muted">({w.code})</span> : null} {w.is_active === false ? <span className="et-muted">· موقوف</span> : null}</div>
                <div className="et-muted">{w.lat?.toFixed(5) ?? 'مفيش إحداثيات'} , {w.lng?.toFixed(5) ?? '—'} · نطاق {w.geofence_radius_m} م · مغادرة {w.departure_distance_m} م</div>
              </div>
              <div className="et-row" style={{ gap: 6 }}>
                <button className="et-btn-ghost" onClick={() => {
                  setWhDraft({
                    id: w.id, name: w.name, code: w.code ?? '', address: w.address ?? '', link: '',
                    lat: w.lat != null ? String(w.lat) : '', lng: w.lng != null ? String(w.lng) : '',
                    geofence: String(w.geofence_radius_m), departure: String(w.departure_distance_m),
                  });
                  setShowWh(true);
                }}>تعديل</button>
                <button className="et-btn-ghost" onClick={() => removeWarehouse(w)}>حذف</button>
              </div>
            </div>
          </div>
        ))}
        {wh.length === 0 && seasonId && <div className="et-empty">مفيش مخازن في الموسم ده.</div>}
        <button className="et-btn-ghost" style={{ marginTop: 8 }} disabled={!seasonId}
                onClick={() => { setWhDraft({ ...emptyWh }); setShowWh(!showWh); }}>{showWh ? 'إلغاء' : 'مخزن جديد'}</button>
        {showWh && (
          <div style={{ marginTop: 8 }}>
            <div className="et-muted" style={{ marginBottom: 4 }}>{whDraft.id ? 'تعديل مخزن' : 'مخزن جديد'}</div>
            <input className="et-input" placeholder="اسم المخزن" value={whDraft.name}
                   onChange={(e) => setWhDraft({ ...whDraft, name: e.target.value })} />
            <input className="et-input" placeholder="لينك اللوكيشن من جوجل مابس (أو اكتب: خط العرض, خط الطول)" value={whDraft.link}
                   onChange={(e) => setWhDraft({ ...whDraft, link: e.target.value })}
                   onBlur={(e) => { if (e.target.value.trim()) applyLink('wh', e.target.value); }}
                   style={{ marginTop: 6 }} />
            <div className="et-row" style={{ gap: 6, marginTop: 6 }}>
              <input className="et-input" placeholder="كود" value={whDraft.code}
                     onChange={(e) => setWhDraft({ ...whDraft, code: e.target.value })} />
              <input className="et-input" placeholder="خط العرض" value={whDraft.lat}
                     onChange={(e) => setWhDraft({ ...whDraft, lat: e.target.value })} />
              <input className="et-input" placeholder="خط الطول" value={whDraft.lng}
                     onChange={(e) => setWhDraft({ ...whDraft, lng: e.target.value })} />
            </div>
            <input className="et-input" placeholder="العنوان (اختياري)" value={whDraft.address}
                   onChange={(e) => setWhDraft({ ...whDraft, address: e.target.value })} style={{ marginTop: 6 }} />
            <div className="et-row" style={{ gap: 6, marginTop: 6 }}>
              <input className="et-input" type="number" placeholder="نطاق الوصول (م)" value={whDraft.geofence}
                     onChange={(e) => setWhDraft({ ...whDraft, geofence: e.target.value })} />
              <input className="et-input" type="number" placeholder="مسافة المغادرة (م)" value={whDraft.departure}
                     onChange={(e) => setWhDraft({ ...whDraft, departure: e.target.value })} />
            </div>
            <button className="et-btn" style={{ marginTop: 8 }} onClick={saveWarehouse}>حفظ المخزن</button>
          </div>
        )}
      </div>

      <div className="et-card">
        <h2 className="et-h1" style={{ fontSize: 18 }}>إعدادات التشغيل</h2>
        <p className="et-sub">الوردية بتبدأ من لحظة تسجيل دخول المندوب المخزن، ومدتها بالساعات من هنا.</p>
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
        <p className="et-sub">الوجهات بتتخصص للمندوب في توزيع اليوم. الصق لينك المكان من جوجل مابس.</p>
        {dest.map((d) => (
          <div key={d.id} style={{ padding: '7px 0', borderBottom: '1px solid var(--line)' }}>
            <div className="et-row" style={{ justifyContent: 'space-between', gap: 6, flexWrap: 'wrap' }}>
              <div>
                <div>{d.name} {d.is_active === false ? <span className="et-muted">· موقوفة</span> : null}</div>
                <div className="et-muted">{d.address ?? '—'} · {d.lat?.toFixed(5) ?? 'مفيش إحداثيات'} , {d.lng?.toFixed(5) ?? '—'} · نطاق {d.radius_m} م</div>
              </div>
              <div className="et-row" style={{ gap: 6 }}>
                <button className="et-btn-ghost" onClick={() => {
                  setDestDraft({
                    id: d.id, name: d.name, address: d.address ?? '', link: '',
                    lat: d.lat != null ? String(d.lat) : '', lng: d.lng != null ? String(d.lng) : '',
                    radius: String(d.radius_m),
                  });
                  setShowDest(true);
                }}>تعديل</button>
                <button className="et-btn-ghost" onClick={() => removeDestination(d)}>حذف</button>
              </div>
            </div>
          </div>
        ))}
        {dest.length === 0 && seasonId && <div className="et-empty">مفيش وجهات في الموسم ده.</div>}
        <button className="et-btn-ghost" style={{ marginTop: 8 }} disabled={!seasonId}
                onClick={() => { setDestDraft({ ...emptyDest }); setShowDest(!showDest); }}>{showDest ? 'إلغاء' : 'وجهة جديدة'}</button>
        {showDest && (
          <div style={{ marginTop: 8 }}>
            <div className="et-muted" style={{ marginBottom: 4 }}>{destDraft.id ? 'تعديل وجهة' : 'وجهة جديدة'}</div>
            <input className="et-input" placeholder="اسم الوجهة" value={destDraft.name}
                   onChange={(e) => setDestDraft({ ...destDraft, name: e.target.value })} />
            <input className="et-input" placeholder="لينك اللوكيشن من جوجل مابس (أو: خط العرض, خط الطول)" value={destDraft.link}
                   onChange={(e) => setDestDraft({ ...destDraft, link: e.target.value })}
                   onBlur={(e) => { if (e.target.value.trim()) applyLink('dest', e.target.value); }}
                   style={{ marginTop: 6 }} />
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
            <button className="et-btn" style={{ marginTop: 8 }} onClick={saveDestination}>حفظ الوجهة</button>
          </div>
        )}
      </div>

      <div className="et-card">
        <h2 className="et-h1" style={{ fontSize: 18 }}>العربيات</h2>
        <p className="et-sub">كل عربية مربوطة بموسم، وتقدر تربطها بمندوب أو تسيبها للتوزيع اليومي.</p>
        {veh.map((v) => (
          <div key={v.id} className="et-row" style={{ justifyContent: 'space-between', padding: '7px 0', borderBottom: '1px solid var(--line)', flexWrap: 'wrap', gap: 6 }}>
            <div style={{ flex: '1 1 140px' }}>
              <div>{v.plate_no} {v.is_active === false ? <span className="et-muted">· موقوفة</span> : null}</div>
              <div className="et-muted">سعة {v.capacity_units ?? '—'}</div>
            </div>
            <select className="et-input" style={{ maxWidth: 190 }} value={v.rep_id ?? ''}
                    onChange={async (e) => {
                      if (!supabase || !seasonId) return;
                      const { error } = await supabase.rpc('save_vehicle', {
                        p_id: v.id, p_season: seasonId, p_plate: v.plate_no,
                        p_capacity: v.capacity_units ?? null, p_rep: e.target.value || null,
                      });
                      if (error) { setError(friendly(error.message)); return; }
                      await load();
                    }}>
              <option value="">مش مربوطة بمندوب</option>
              {reps.map((r) => <option key={r.id} value={r.id}>{r.full_name}</option>)}
            </select>
            <div className="et-row" style={{ gap: 6 }}>
              <button className="et-btn-ghost" onClick={() => {
                setVehDraft({ id: v.id, plate: v.plate_no, capacity: v.capacity_units != null ? String(v.capacity_units) : '', rep: v.rep_id ?? '' });
                setShowVeh(true);
              }}>تعديل</button>
              <button className="et-btn-ghost" onClick={() => removeVehicle(v)}>حذف</button>
            </div>
          </div>
        ))}
        {veh.length === 0 && seasonId && <div className="et-empty">مفيش عربيات مسجلة في الموسم ده.</div>}
        <button className="et-btn-ghost" style={{ marginTop: 8 }} disabled={!seasonId}
                onClick={() => { setVehDraft({ ...emptyVeh }); setShowVeh(!showVeh); }}>{showVeh ? 'إلغاء' : 'عربية جديدة'}</button>
        {showVeh && (
          <div style={{ marginTop: 8 }}>
            <div className="et-muted" style={{ marginBottom: 4 }}>{vehDraft.id ? 'تعديل عربية' : 'عربية جديدة'}</div>
            <input className="et-input" placeholder="رقم اللوحة" value={vehDraft.plate}
                   onChange={(e) => setVehDraft({ ...vehDraft, plate: e.target.value })} />
            <div className="et-row" style={{ gap: 6, marginTop: 6 }}>
              <input className="et-input" type="number" placeholder="السعة بالوحدات" value={vehDraft.capacity}
                     onChange={(e) => setVehDraft({ ...vehDraft, capacity: e.target.value })} />
              <select className="et-input" value={vehDraft.rep} onChange={(e) => setVehDraft({ ...vehDraft, rep: e.target.value })}>
                <option value="">مش مربوطة بمندوب</option>
                {reps.map((r) => <option key={r.id} value={r.id}>{r.full_name}</option>)}
              </select>
            </div>
            <button className="et-btn" style={{ marginTop: 8 }} onClick={saveVehicle}>حفظ العربية</button>
          </div>
        )}
      </div>
    </div>
  );
}
