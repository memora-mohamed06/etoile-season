import { useEffect, useState } from 'react';
import { supabase } from '../supabase';
import { friendly } from '../errors';

type Rep = { id: string; code: string | null; full_name: string; phone: string | null };
type Warehouse = { id: string; name: string; code: string | null };
type Vehicle = { id: string; plate_no: string; capacity_units: number | null };
type Destination = { id: string; name: string };
type Assign = {
  rep_id: string; code: string | null; name: string; phone: string | null;
  trip_id: string | null; warehouse_id: string | null; warehouse_name: string | null;
  vehicle_id: string | null; vehicle_plate: string | null;
  arrival: string | null; departure: string | null; grace: number | null; note: string | null;
  started: boolean; destinations: { id: string; name: string; seq: number }[];
};

const today = () => new Date().toISOString().slice(0, 10);
const hhmm = (t: string | null) => (t ? t.slice(0, 5) : '');

export default function DayPlan({ seasonId }: { seasonId: string | null }) {
  const [date, setDate] = useState(today());
  const [reps, setReps] = useState<Rep[]>([]);
  const [wh, setWh] = useState<Warehouse[]>([]);
  const [veh, setVeh] = useState<Vehicle[]>([]);
  const [dest, setDest] = useState<Destination[]>([]);
  const [rows, setRows] = useState<Record<string, Assign>>({});
  const [pick, setPick] = useState<Record<string, string[]>>({});
  const [open, setOpen] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [msg, setMsg] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  async function load() {
    if (!supabase || !seasonId) return;
    const [{ data: r }, { data: w }, { data: v }, { data: d }, { data: a }] = await Promise.all([
      supabase.from('reps').select('id, code, full_name, phone').eq('season_id', seasonId).eq('status', 'active').order('full_name'),
      supabase.from('warehouses').select('id, name, code').eq('season_id', seasonId).eq('is_active', true).order('name'),
      supabase.from('vehicles').select('id, plate_no, capacity_units').eq('season_id', seasonId),
      supabase.from('destinations').select('id, name').eq('season_id', seasonId).eq('is_active', true).order('name'),
      supabase.rpc('day_assignments', { p_season: seasonId, p_date: date }),
    ]);
    setReps((r as Rep[]) ?? []);
    setWh((w as Warehouse[]) ?? []);
    setVeh((v as Vehicle[]) ?? []);
    setDest((d as Destination[]) ?? []);
    const list = (a as Assign[]) ?? [];
    const map: Record<string, Assign> = {};
    const picks: Record<string, string[]> = {};
    for (const x of list) { map[x.rep_id] = x; picks[x.rep_id] = (x.destinations ?? []).map((z) => z.id); }
    setRows(map);
    setPick(picks);
  }

  useEffect(() => { load(); }, [seasonId, date]);

  function setField(repId: string, field: keyof Assign, value: string | null) {
    setRows((prev) => ({ ...prev, [repId]: { ...(prev[repId] ?? ({} as Assign)), [field]: value } }));
  }

  function toggleDest(repId: string, destId: string) {
    setPick((prev) => {
      const cur = prev[repId] ?? [];
      return { ...prev, [repId]: cur.includes(destId) ? cur.filter((x) => x !== destId) : [...cur, destId] };
    });
  }

  async function save(rep: Rep) {
    if (!supabase || !seasonId) return;
    setBusy(true); setError(null); setMsg(null);
    const row = rows[rep.id] ?? ({} as Assign);
    const { error } = await supabase.rpc('set_day_assignment', {
      p_rep: rep.id, p_date: date,
      p_warehouse: row.warehouse_id || null, p_vehicle: row.vehicle_id || null,
      p_destination_ids: pick[rep.id] ?? [],
      p_arrival: hhmm(row.arrival ?? null) || null,
      p_departure: hhmm(row.departure ?? null) || null,
      p_grace: row.grace ?? 10,
      p_note: row.note ?? null,
    });
    setBusy(false);
    if (error) { setError(friendly(error.message)); return; }
    setMsg(`اتحفظ توزيع ${rep.full_name} — ${(pick[rep.id] ?? []).length} وجهة`);
    setOpen(null); await load();
  }

  async function clear(rep: Rep) {
    if (!supabase) return;
    if (!confirm(`إلغاء توزيع ${rep.full_name} يوم ${date}؟`)) return;
    setBusy(true); setError(null);
    const { error } = await supabase.rpc('clear_day_assignment', { p_rep: rep.id, p_date: date });
    setBusy(false);
    if (error) { setError(friendly(error.message)); return; }
    setMsg(`اتلغى توزيع ${rep.full_name}`); await load();
  }

  const assignedCount = Object.values(rows).filter((r) => r.warehouse_id || (r.destinations ?? []).length).length;

  if (!seasonId) return <div className="et-card"><div className="et-empty">اختار موسم أول.</div></div>;

  return (
    <div className="et-grid">
      <div className="et-card">
        <h1 className="et-h1">توزيع اليوم</h1>
        <p className="et-sub">لكل مندوب: المخزن والعربية والوجهات بالترتيب — بتاريخ. التوزيع بيتحوّل لرحلة فعلية يوم التنفيذ.</p>
        <div className="et-row" style={{ gap: 8, alignItems: 'center', marginBottom: 8, flexWrap: 'wrap' }}>
          <label>التاريخ</label>
          <input className="et-input" type="date" style={{ maxWidth: 190 }} value={date} onChange={(e) => setDate(e.target.value)} />
          <span className="et-muted">{assignedCount} من {reps.length} مندوب ليهم توزيع</span>
        </div>
        {error && <div className="et-err">{error}</div>}
        {msg && <div className="et-muted" style={{ marginBottom: 6 }}>{msg}</div>}
        {reps.length === 0 && <div className="et-empty">مفيش مناديب نشطين في الموسم ده. ضيفهم من شاشة المناديب.</div>}

        {reps.map((rep) => {
          const row = rows[rep.id] ?? ({} as Assign);
          const picked = pick[rep.id] ?? [];
          const isOpen = open === rep.id;
          return (
            <div key={rep.id} style={{ padding: '10px 0', borderBottom: '1px solid var(--line)' }}>
              <div className="et-row" style={{ justifyContent: 'space-between', gap: 8, flexWrap: 'wrap' }}>
                <div>
                  <div>
                    {rep.full_name} {rep.code ? <span className="et-muted">({rep.code})</span> : null}
                    {row.started ? <span className="et-muted"> · بدأ يومه</span> : null}
                  </div>
                  <div className="et-muted">
                    {row.warehouse_name ? `مخزن: ${row.warehouse_name}` : 'مفيش مخزن'} · {picked.length} وجهة
                    {row.vehicle_plate ? ` · عربية ${row.vehicle_plate}` : ''}
                  </div>
                </div>
                <div className="et-row" style={{ gap: 6 }}>
                  <button className="et-btn-ghost" onClick={() => setOpen(isOpen ? null : rep.id)}>{isOpen ? 'إغلاق' : 'توزيع'}</button>
                  {(row.warehouse_id || picked.length > 0) && <button className="et-btn-ghost" onClick={() => clear(rep)}>إلغاء</button>}
                </div>
              </div>

              {isOpen && (
                <div style={{ marginTop: 8, padding: 8, border: '1px solid var(--line)', borderRadius: 10 }}>
                  <div className="et-row" style={{ gap: 6, flexWrap: 'wrap' }}>
                    <select className="et-input" style={{ maxWidth: 210 }} value={row.warehouse_id ?? ''}
                            onChange={(e) => setField(rep.id, 'warehouse_id', e.target.value || null)}>
                      <option value="">اختار المخزن</option>
                      {wh.map((w) => <option key={w.id} value={w.id}>{w.name}{w.code ? ` (${w.code})` : ''}</option>)}
                    </select>
                    <select className="et-input" style={{ maxWidth: 190 }} value={row.vehicle_id ?? ''}
                            onChange={(e) => setField(rep.id, 'vehicle_id', e.target.value || null)}>
                      <option value="">عربية (اختياري)</option>
                      {veh.map((v) => <option key={v.id} value={v.id}>{v.plate_no}{v.capacity_units ? ` · ${v.capacity_units}` : ''}</option>)}
                    </select>
                    <input className="et-input" type="time" style={{ maxWidth: 120 }} value={hhmm(row.arrival ?? null)}
                           onChange={(e) => setField(rep.id, 'arrival', e.target.value)} title="ميعاد الحضور" />
                    <input className="et-input" type="time" style={{ maxWidth: 120 }} value={hhmm(row.departure ?? null)}
                           onChange={(e) => setField(rep.id, 'departure', e.target.value)} title="ميعاد الانصراف" />
                  </div>

                  <div style={{ marginTop: 8 }}>
                    <div className="et-muted" style={{ marginBottom: 4 }}>الوجهات ({picked.length}) — بترتيب الاختيار</div>
                    <div style={{ maxHeight: 220, overflow: 'auto', border: '1px solid var(--line)', borderRadius: 8, padding: 6 }}>
                      {dest.length === 0 && <div className="et-empty">مفيش وجهات. ضيفها من الإعدادات.</div>}
                      {dest.map((d) => {
                        const idx = picked.indexOf(d.id);
                        return (
                          <label key={d.id} style={{ display: 'flex', alignItems: 'center', gap: 8, padding: '4px 2px' }}>
                            <input type="checkbox" checked={idx >= 0} onChange={() => toggleDest(rep.id, d.id)} />
                            <span style={{ flex: 1 }}>{d.name}</span>
                            {idx >= 0 && <span className="et-muted">#{idx + 1}</span>}
                          </label>
                        );
                      })}
                    </div>
                  </div>

                  <div className="et-row" style={{ gap: 6, marginTop: 8 }}>
                    <button className="et-btn" disabled={busy} onClick={() => save(rep)}>حفظ التوزيع</button>
                    <button className="et-btn-ghost" onClick={() => setOpen(null)}>إلغاء</button>
                  </div>
                </div>
              )}
            </div>
          );
        })}
      </div>
    </div>
  );
}
