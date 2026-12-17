// The database speaks English on purpose (it is the same for every client); the UI answers in Arabic.
const MAP: [RegExp, string][] = [
  [/outside warehouse geofence/i, 'انت بره نطاق المخزن. لازم تكون جوه النطاق عشان تسجل.'],
  [/GPS accuracy too low/i, 'دقة الموقع ضعيفة. استنى ثانية في مكان مكشوف وجرّب تاني.'],
  [/GPS coordinates required|GPS required/i, 'محتاج قراءة موقع قبل التسجيل.'],
  [/departure needs at least/i, 'لسه قريب من المخزن. لازم تبعد عن المخزن المسافة المطلوبة الأول.'],
  [/out of sequence/i, 'الخطوة دي مش مسموحة دلوقتي. نفّذ الخطوة اللي قبلها.'],
  [/cannot close the day/i, 'مش ينفع تقفل اليوم قبل ما تخلص كل الوجهات أو تسجل سبب تخطيها.'],
  [/not allowed/i, 'مالكش صلاحية للعملية دي.'],
  [/not authenticated/i, 'الجلسة انتهت. سجل دخول تاني.'],
  [/too many attempts/i, 'محاولات كتير. استنى شوية وجرّب تاني.'],
  [/reason required/i, 'لازم تكتب سبب.'],
  [/exceeds the limit/i, 'عدد الوجهات أكبر من المسموح للمندوب.'],
  [/warehouse not found/i, 'المخزن مش موجود.'],
];

export function friendly(message: string): string {
  for (const [re, ar] of MAP) if (re.test(message)) return ar;
  return 'حصل خطأ غير متوقع. جرّب تاني، ولو اتكرر قول للمدير.';
}
