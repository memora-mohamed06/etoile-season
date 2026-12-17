// Arabic date entry: three explicit lists, so nobody has to guess day/month order.
const MONTHS = ['يناير','فبراير','مارس','أبريل','مايو','يونيو','يوليو','أغسطس','سبتمبر','أكتوبر','نوفمبر','ديسمبر'];

export default function DateField({ value, onChange }: { value: string; onChange: (v: string) => void }) {
  const [y, m, d] = value ? value.split('-').map(Number) : [0, 0, 0];
  const daysIn = (yy: number, mm: number) => new Date(yy || 2000, mm || 1, 0).getDate();
  const thisYear = new Date().getFullYear();
  const years = Array.from({ length: 6 }, (_, i) => thisYear - 1 + i);

  function set(py = y, pm = m, pd = d) {
    if (!py || !pm || !pd) { onChange(''); return; }
    const max = daysIn(py, pm);
    onChange(`${py}-${String(pm).padStart(2, '0')}-${String(Math.min(pd, max)).padStart(2, '0')}`);
  }

  return (
    <div className="et-row" style={{ gap: 6, direction: 'rtl' }}>
      <select className="et-input" style={{ flex: '0 0 90px' }} value={d || ''} aria-label="اليوم"
              onChange={(e) => set(y, m, Number(e.target.value))}>
        <option value="">يوم</option>
        {Array.from({ length: daysIn(y, m) }, (_, i) => i + 1).map((n) => <option key={n} value={n}>{n}</option>)}
      </select>
      <select className="et-input" style={{ flex: '1 1 auto' }} value={m || ''} aria-label="الشهر"
              onChange={(e) => set(y, Number(e.target.value), d)}>
        <option value="">شهر</option>
        {MONTHS.map((name, i) => <option key={name} value={i + 1}>{name}</option>)}
      </select>
      <select className="et-input" style={{ flex: '0 0 100px' }} value={y || ''} aria-label="السنة"
              onChange={(e) => set(Number(e.target.value), m, d)}>
        <option value="">سنة</option>
        {years.map((n) => <option key={n} value={n}>{n}</option>)}
      </select>
    </div>
  );
}
