import { Capacitor, registerPlugin } from '@capacitor/core';
import type { BackgroundGeolocationPlugin, Location, CallbackError } from '@capacitor-community/background-geolocation';
import { call } from './offline';

// The plugin ships native code only; the JS side is a registered proxy.
const BackgroundGeolocation = registerPlugin<BackgroundGeolocationPlugin>('BackgroundGeolocation');

// Background tracking.
// On Android (the installed APK) the native plugin keeps a foreground service running,
// so points keep arriving while the app is in the background or the screen is off.
// In a browser there is no background service: we fall back to watchPosition while the page is open.

let watcherId: string | null = null;
let webWatchId: number | null = null;

export const isNative = () => Capacitor.isNativePlatform();

async function sendPoint(p: { lat: number; lng: number; accuracy?: number | null; speed?: number | null; heading?: number | null; at: string }) {
  await call('record_gps_point', {
    p_lat: p.lat, p_lng: p.lng, p_accuracy: p.accuracy ?? null,
    p_speed: p.speed ?? null, p_heading: p.heading ?? null,
    p_device_time: p.at, p_source: isNative() ? 'background' : 'foreground',
  }, 'نقطة موقع');
}

export async function startTracking(): Promise<{ ok: boolean; message: string }> {
  if (watcherId !== null || webWatchId !== null) return { ok: true, message: 'التتبع شغال بالفعل.' };

  if (isNative()) {
    try {
      watcherId = await BackgroundGeolocation.addWatcher(
        {
          backgroundMessage: 'إيتوال بيسجل موقعك أثناء يوم العمل',
          backgroundTitle: 'التتبع شغال',
          requestPermissions: true,
          stale: false,
          distanceFilter: 50,
        },
        (location?: Location, error?: CallbackError) => {
          if (error) return;
          if (!location) return;
          void sendPoint({
            lat: location.latitude, lng: location.longitude,
            accuracy: location.accuracy ?? null, speed: location.speed ?? null,
            heading: location.bearing ?? null, at: new Date(location.time ?? Date.now()).toISOString(),
          });
        },
      );
      return { ok: true, message: 'التتبع شغال في الخلفية.' };
    } catch (e) {
      return { ok: false, message: `مقدرتش أشغل التتبع: ${String((e as Error)?.message ?? e)}` };
    }
  }

  if (typeof navigator === 'undefined' || !navigator.geolocation) {
    return { ok: false, message: 'المتصفح ده مش بيدعم تحديد الموقع.' };
  }
  webWatchId = navigator.geolocation.watchPosition(
    (pos) => {
      void sendPoint({
        lat: pos.coords.latitude, lng: pos.coords.longitude,
        accuracy: pos.coords.accuracy ?? null, speed: pos.coords.speed ?? null,
        heading: pos.coords.heading ?? null, at: new Date(pos.timestamp).toISOString(),
      });
    },
    () => { /* permission refused or no fix */ },
    { enableHighAccuracy: true, maximumAge: 15000, timeout: 30000 },
  );
  return { ok: true, message: 'التتبع شغال والتطبيق مفتوح. في الخلفية محتاج تطبيق الأندرويد.' };
}

export async function stopTracking(): Promise<void> {
  if (watcherId !== null) { try { await BackgroundGeolocation.removeWatcher({ id: watcherId }); } catch { /* already gone */ } watcherId = null; }
  if (webWatchId !== null && typeof navigator !== 'undefined') {
    navigator.geolocation.clearWatch(webWatchId); webWatchId = null;
  }
}

export const trackingOn = () => watcherId !== null || webWatchId !== null;
