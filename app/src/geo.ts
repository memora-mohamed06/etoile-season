export type Fix = { lat: number; lng: number; accuracy: number | null; at: Date };

export function getFix(timeoutMs = 15000): Promise<Fix> {
  return new Promise((resolve, reject) => {
    if (!('geolocation' in navigator)) { reject(new Error('الجهاز مش بيدعم تحديد الموقع')); return; }
    navigator.geolocation.getCurrentPosition(
      (p) => resolve({ lat: p.coords.latitude, lng: p.coords.longitude, accuracy: p.coords.accuracy, at: new Date() }),
      (e) => reject(new Error(
        e.code === e.PERMISSION_DENIED ? 'لازم تسمح بالوصول للموقع عشان تسجل'
        : e.code === e.POSITION_UNAVAILABLE ? 'مش قادر أحدد موقعك دلوقتي، جرّب في مكان مكشوف'
        : 'تحديد الموقع خد وقت طويل، جرّب تاني')),
      { enableHighAccuracy: true, timeout: timeoutMs, maximumAge: 0 },
    );
  });
}

export function distanceM(aLat: number, aLng: number, bLat: number, bLng: number): number {
  const R = 6371000, toRad = (d: number) => (d * Math.PI) / 180;
  const dLat = toRad(bLat - aLat), dLng = toRad(bLng - aLng);
  const h = Math.sin(dLat / 2) ** 2 + Math.cos(toRad(aLat)) * Math.cos(toRad(bLat)) * Math.sin(dLng / 2) ** 2;
  return 2 * R * Math.asin(Math.sqrt(h));
}
