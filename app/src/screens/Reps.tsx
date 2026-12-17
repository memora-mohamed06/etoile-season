import { useEffect, useRef, useState } from 'react';
import * as XLSX from 'xlsx';
import { supabase } from '../supabase';
import { friendly } from '../errors';
import type { Rep, Warehouse } from '../types';

type ImportRow = { row_no: number; code: string | null; full_name: string | null; action: string; message: string | null };

type Draft = {
  id?: string;
  code: string;
  full_name: string;
  phone: string;
  warehouse_id: string;
  max_destinations: string;
  status: Rep['status'];
};

const EMPTY: Draft = { code: '', full_name: '', phone: '', warehouse_id: '', max_destinations: '5', status: 'active' };

const STATUS_AR: Record<string, string> = { active: 'نشط', suspended: 'موقوف', archived: 'مؤرشف' };

export default function Reps({
  version = 0,
  seasonId = null,
  seasonName = null,
}: { version?: number; seasonId?: string | null; seasonName?: string | null }) {
  const [reps, setReps] = useState<Rep[]>([]);
  const [warehouses, setWarehouses] = useState<Warehouse[]>([]);
  const [draft, setDraft] = useState<Draft | null>(null);
  const [rows, setRows] = useState<ImportRow[] | null>(null);
  const [payload, setPayload] = useState<unknown[] | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [saved, setSaved] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const fileRef = useRef<HTMLInputElement>(null);

  async function load() {
    if (!supabase) return;
    const { data: wh } = await supabase.from('warehouses').select('id, name, code').order('name');
    setWarehouses((wh as Warehouse[]) ?? []);
    if (!seasonId) { setReps([]); return; }
    const { data, error } = await supabase
      .from('reps')
      .select('id, season_id, code, full_name, phone, warehouse_id, status, max_destinations')
      .eq('season_id', seasonId)
      .order('code');
    if (error) { setError(friendly(error.message)); return; }
    setReps((data as Rep[]) ?? []);
  }

  useEffect(() => { load(); }, [version, seasonId]);

  async function save() {
    if (!draft || !seasonId || !supabase) return;
    setError(null); setSaved(null);
    if (!draft.full_name.trim()) { setError('اسم المندوب مطلوب'); return; }
    const body = {
      season_id: seasonId,
      code: draft.code.trim() || null,
      full_name: draft.full_name.trim(),
      phone: draft.phone.trim() || null,
      warehouse_id: draft.warehouse_id || null,
      max_destinations: Number(draft.max_destinations || 5),
      status: draft.status,
    };
    setBusy(true);
    const res = draft.id
      ? await supabase.from('reps').update(body).eq('id', draft.id)
      : await supabase.from('reps').insert(body);
    setBusy(false);
    if (res.error) { setError(friendly(res.error.message)); return; }
    setSaved(draft.id ?? 'new');
    setDraft(null);
    await load();
  }

  async function setStatus(rep: Rep, status: Rep['status']) {
    if (!supabase) return;
    setError(null);
    const { error } = await supabase.from('reps').update({ status }).eq('id', rep.id);
    if (error) { setError(friendly(error.message)); return; }
    await load();
  }

  function downloadTemplate() {
    const ws = XLSX.utils.aoa_to_sheet([
      ['كود المندوب', 'الاسم', 'المخزن', 'الوردية', 'الحالة'],
      ['1001', 'أحمد سيد', 'مخزن السيدة', 'صباحي', 'نشط'],
    ]);
    const wb = XLSX.utils.book_new();
    XLSX.utils.book_append_sheet(wb, ws, 'مناديب');
    XLSX.writeFile(wb, 'نموذج-مناديب-إيتوال.xlsx');
  }

  async function parseFile(file: File) {
    setError(null); setRows(null);
    if (!seasonId) { setError('اختار موسم من فوق الأول'); return; }
    const buf = await file.arrayBuffer();
    const wb = XLSX.read(buf);
    const sheet = wb.Sheets[wb.SheetNames[0]];
    const raw = XLSX.utils.sheet_to_json<Record<string, unknown>>(sheet, { defval: '' });
    const mapped = raw.map((r) => ({
      code: String(r['كود المندوب'] ?? r['code'] ?? r['الكود'] ?? '').trim(),
      full_name: String(r['الاسم'] ?? r['name'] ?? r['الاسم بالكامل'] ?? '').trim(),
      warehouse: String(r['المخزن'] ?? r['warehouse'] ?? '').trim(),
      shift: String(r['الوردية'] ?? r['shift'] ?? '').trim(),
      status: String(r['الحالة'] ?? r['status'] ?? '').trim(),
    }));
    if (!mapped.length) { setError('الملف فاضي أو الأعمدة مش مفهومة'); return; }
    const { data, error } = await supabase!.rpc('import_reps', {
      p_season: seasonId, p_rows: mapped, p_dry_run: true,
    });
    if (error) { setError(friendly(error.message)); return; }
    setPayload(mapped);
    setRows((data as ImportRow[]) ?? []);
  }

  async function commit() {
    if (!payload || !seasonId) return;
    setBusy(true);
    const { error } = await supabase!.rpc('import_reps', { p_season: seasonId, p_rows: payload, p_dry_run: false });
    setBusy(false);
    if (error) { setError(friendly(error.message)); return; }
    setRows(null); setPayload(null);
    if (fileRef.current) fileRef.current.value = '';
    await load();
  }

  const counts = rows ? {
    insert: rows.filter((r) => r.action === 'insert').length,
    update: rows.filter((r) => r.action === 'update').length,
    duplicate: rows.filter((r) => r.action === 'duplicate').length,
    error: rows.filter((r) => r.action === 'error').length,
  } : null;

  const whName = (id: string | null) => warehouses.find((w) => w.id === id)?.name ?? '—';

  return (
    <div className="et-grid">
      <div className="et-card">
        <div className="et-row" style={{ justifyContent: 'space-between' }}>
          <div>
            <h1 className="et-h1">إدارة المناديب</h1>
            <p className="et-sub">{seasonName ?? 'اختار موسم من فوق'}</p>
          </div>
          <div className="et-row" style={{ gap: 8 }}>
            <span className="et-chip">{reps.length} مندوب</span>
            <button className="et-btn" disabled={!seasonId} onClick={() => { setDraft({ ...EMPTY }); setSaved(null); }}>
              مندوب جديد
            </button>
          </div>
        </div>

        {error && <div className="et-err">{error}</div>}
        {saved === 'new' && <div className="et-ok">اتضاف المندوب.</div>}

        {draft && (
          <div className="et-card" style={{ marginTop: 12, background: 'var(--soft, #f7f6f3)' }}>
            <div className="et-row" style={{ justifyContent: 'space-between' }}>
              <b>{draft.id ? 'تعديل مندوب' : 'مندوب جديد'}</b>
              <button className="et-btn-ghost" onClick={() => setDraft(null)}>إلغاء</button>
            </div>
            <div className="et-grid" style={{ gridTemplateColumns: 'repeat(auto-fill, minmax(180px, 1fr))', marginTop: 8 }}>
              <div>
                <label className="et-label">كود المندوب</label>
                <input className="et-input" value={draft.code} onChange={(e) => setDraft({ ...draft, code: e.target.value })} />
              </div>
              <div>
                <label className="et-label">الاسم</label>
                <input className="et-input" value={draft.full_name} onChange={(e) => setDraft({ ...draft, full_name: e.target.value })} />
              </div>
              <div>
                <label className="et-label">الموبايل</label>
                <input className="et-input" value={draft.phone} onChange={(e) => setDraft({ ...draft, phone: e.target.value })} />
              </div>
              <div>
                <label className="et-label">المخزن</label>
                <select className="et-input" value={draft.warehouse_id} onChange={(e) => setDraft({ ...draft, warehouse_id: e.target.value })}>
                  <option value="">— بدون —</option>
                  {warehouses.map((w) => <option key={w.id} value={w.id}>{w.name}</option>)}
                </select>
              </div>
              <div>
                <label className="et-label">حد الوجهات في اليوم</label>
                <input className="et-input" type="number" min={0} value={draft.max_destinations}
                       onChange={(e) => setDraft({ ...draft, max_destinations: e.target.value })} />
              </div>
              <div>
                <label className="et-label">الحالة</label>
                <select className="et-input" value={draft.status} onChange={(e) => setDraft({ ...draft, status: e.target.value as Rep['status'] })}>
                  <option value="active">نشط</option>
                  <option value="suspended">موقوف</option>
                  <option value="archived">مؤرشف</option>
                </select>
              </div>
            </div>
            <button className="et-btn" style={{ marginTop: 10 }} disabled={busy} onClick={save}>حفظ</button>
          </div>
        )}

        <div style={{ marginTop: 12 }}>
          {reps.length === 0 && seasonId && <div className="et-empty">مفيش مناديب في الموسم ده بعد.</div>}
          {reps.map((r) => (
            <div key={r.id} className="et-row" style={{ justifyContent: 'space-between', padding: '9px 0', borderBottom: '1px solid var(--line)', flexWrap: 'wrap' }}>
              <div style={{ flex: '1 1 200px' }}>
                <div>{r.full_name}</div>
                <div className="et-muted">
                  {r.code ?? 'بدون كود'} · {whName(r.warehouse_id)} · حد الوجهات {r.max_destinations}
                  {r.phone ? ` · ${r.phone}` : ''}
                </div>
              </div>
              <div className="et-row" style={{ gap: 6 }}>
                <span className={`et-chip ${r.status === 'active' ? 'ok' : 'warn'}`}>{STATUS_AR[r.status] ?? r.status}</span>
                <button className="et-btn-ghost" onClick={() => setDraft({
                  id: r.id, code: r.code ?? '', full_name: r.full_name, phone: r.phone ?? '',
                  warehouse_id: r.warehouse_id ?? '', max_destinations: String(r.max_destinations), status: r.status,
                })}>تعديل</button>
                {r.status === 'active'
                  ? <button className="et-btn-ghost" onClick={() => setStatus(r, 'suspended')}>إيقاف</button>
                  : <button className="et-btn-ghost" onClick={() => setStatus(r, 'active')}>تفعيل</button>}
                {r.status !== 'archived' && <button className="et-btn-ghost" onClick={() => setStatus(r, 'archived')}>أرشفة</button>}
              </div>
            </div>
          ))}
        </div>
      </div>

      <div className="et-card">
        <h2 className="et-h1" style={{ fontSize: 18 }}>استيراد من Excel</h2>
        <p className="et-sub">أعمدة: كود المندوب، الاسم، المخزن، الوردية، الحالة. بيراجع كل صف قبل ما يعتمد، والمكرر مش بيتضاف مرتين.</p>
        <div className="et-row" style={{ gap: 8, marginTop: 8 }}>
          <button className="et-btn-ghost" onClick={downloadTemplate}>نزّل النموذج</button>
          <input ref={fileRef} type="file" accept=".xlsx,.xls,.csv"
                 onChange={(e) => { const f = e.target.files?.[0]; if (f) parseFile(f); }} />
        </div>

        {counts && (
          <div style={{ marginTop: 12 }}>
            <div className="et-row" style={{ gap: 6 }}>
              <span className="et-chip ok">جديد {counts.insert}</span>
              <span className="et-chip">تحديث {counts.update}</span>
              <span className="et-chip warn">مكرر {counts.duplicate}</span>
              <span className="et-chip warn">خطأ {counts.error}</span>
            </div>
            <div style={{ marginTop: 10, maxHeight: 220, overflow: 'auto' }}>
              {rows!.map((r) => (
                <div key={r.row_no} className="et-muted" style={{ padding: '4px 0', borderBottom: '1px solid var(--line)' }}>
                  صف {r.row_no}: {r.full_name ?? '—'} {r.code ? `(${r.code})` : ''} — {r.message}
                </div>
              ))}
            </div>
            <button className="et-btn" disabled={busy || counts.error === rows!.length} onClick={commit}>اعتماد الاستيراد</button>
          </div>
        )}
      </div>
    </div>
  );
}
