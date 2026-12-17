import { useEffect, useRef, useState } from 'react';
import * as XLSX from 'xlsx';
import { supabase } from '../supabase';
import type { Rep, Season } from '../types';

type ImportRow = { row_no: number; code: string | null; full_name: string | null; action: string; message: string | null };

export default function Reps({ version = 0 }: { version?: number }) {
  const [season, setSeason] = useState<Season | null>(null);
  const [reps, setReps] = useState<Rep[]>([]);
  const [rows, setRows] = useState<ImportRow[] | null>(null);
  const [payload, setPayload] = useState<unknown[] | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const fileRef = useRef<HTMLInputElement>(null);

  async function load() {
    if (!supabase) return;
    const { data: seasons } = await supabase.from('seasons').select('*').eq('status', 'active').limit(1);
    const s = (seasons?.[0] as Season) ?? null;
    setSeason(s);
    if (!s) return;
    const { data, error } = await supabase.from('reps').select('*').eq('season_id', s.id).order('code');
    if (error) { setError(error.message); return; }
    setReps((data as Rep[]) ?? []);
  }

  useEffect(() => { load(); }, [version]);

  async function parseFile(file: File) {
    setError(null); setRows(null);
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
    if (!season) { setError('مفيش موسم نشط'); return; }
    const { data, error } = await supabase!.rpc('import_reps', {
      p_season: season.id, p_rows: mapped, p_dry_run: true,
    });
    if (error) { setError(error.message); return; }
    setPayload(mapped);
    setRows((data as ImportRow[]) ?? []);
  }

  async function commit() {
    if (!payload || !season) return;
    setBusy(true);
    const { error } = await supabase!.rpc('import_reps', { p_season: season.id, p_rows: payload, p_dry_run: false });
    setBusy(false);
    if (error) { setError(error.message); return; }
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

  return (
    <div className="et-grid">
      <div className="et-card">
        <div className="et-row" style={{ justifyContent: 'space-between' }}>
          <div>
            <h1 className="et-h1">إدارة المناديب</h1>
            <p className="et-sub">{season ? season.name : 'مفيش موسم نشط'}</p>
          </div>
          <span className="et-chip">{reps.length} مندوب</span>
        </div>
        {error && <div className="et-err">{error}</div>}
        <div style={{ marginTop: 12 }}>
          {reps.length === 0 && <div className="et-empty">مفيش مناديب في الموسم ده بعد.</div>}
          {reps.map((r) => (
            <div key={r.id} className="et-row" style={{ justifyContent: 'space-between', padding: '8px 0', borderBottom: '1px solid var(--line)' }}>
              <div>
                <div>{r.full_name}</div>
                <div className="et-muted">{r.code ?? 'بدون كود'} · حد الوجهات {r.max_destinations}</div>
              </div>
              <span className={`et-chip ${r.status === 'active' ? 'ok' : 'warn'}`}>
                {r.status === 'active' ? 'نشط' : r.status === 'suspended' ? 'موقوف' : 'مؤرشف'}
              </span>
            </div>
          ))}
        </div>
      </div>

      <div className="et-card">
        <h2 className="et-h1" style={{ fontSize: 18 }}>استيراد من Excel</h2>
        <p className="et-sub">أعمدة متوقعة: كود المندوب، الاسم، المخزن، الوردية، الحالة. بيراجع قبل ما يعتمد.</p>
        <input ref={fileRef} type="file" accept=".xlsx,.xls,.csv" style={{ marginTop: 12 }}
               onChange={(e) => { const f = e.target.files?.[0]; if (f) parseFile(f); }} />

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
            <button className="et-btn" disabled={busy} onClick={commit}>اعتماد الاستيراد</button>
          </div>
        )}
      </div>
    </div>
  );
}
