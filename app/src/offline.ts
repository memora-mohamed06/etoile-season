import { supabase } from './supabase';

// Offline-first queue for rep actions.
// Every action that changes the day is written to the queue first, then sent.
// If the network is down the action stays queued and is replayed later, in order,
// with the same client_event_id so the server never records it twice.

export type QueuedCall = {
  id: string;
  rpc: string;
  params: Record<string, unknown>;
  at: string;
  tries: number;
  label: string;
};

const KEY = 'etoile.queue.v1';

function read(): QueuedCall[] {
  try {
    const raw = localStorage.getItem(KEY);
    return raw ? (JSON.parse(raw) as QueuedCall[]) : [];
  } catch { return []; }
}

function write(q: QueuedCall[]) {
  try { localStorage.setItem(KEY, JSON.stringify(q)); } catch { /* storage full or blocked */ }
  window.dispatchEvent(new CustomEvent('etoile-queue', { detail: q.length }));
}

export function pending(): QueuedCall[] { return read(); }
export function pendingCount(): number { return read().length; }

export function enqueue(rpc: string, params: Record<string, unknown>, label: string) {
  const q = read();
  q.push({ id: crypto.randomUUID(), rpc, params, at: new Date().toISOString(), tries: 0, label });
  write(q);
}

/** True when the failure looks like a network problem rather than the server refusing. */
function isNetworkError(err: unknown): boolean {
  const m = String((err as { message?: string })?.message ?? err ?? '').toLowerCase();
  return m.includes('failed to fetch') || m.includes('networkerror') || m.includes('network request failed')
    || m.includes('timeout') || m.includes('load failed') || (typeof navigator !== 'undefined' && !navigator.onLine);
}

/**
 * Runs an RPC now; if the network is unavailable it queues it instead.
 * Returns { queued: true } when the action is waiting for a connection.
 */
export async function call(rpc: string, params: Record<string, unknown>, label: string):
  Promise<{ queued: boolean; error?: string }> {
  if (!supabase) return { queued: false, error: 'not configured' };
  if (typeof navigator !== 'undefined' && !navigator.onLine) {
    enqueue(rpc, params, label);
    return { queued: true };
  }
  try {
    const { error } = await supabase.rpc(rpc, params);
    if (!error) return { queued: false };
    if (isNetworkError(error)) { enqueue(rpc, params, label); return { queued: true }; }
    return { queued: false, error: error.message };
  } catch (e) {
    if (isNetworkError(e)) { enqueue(rpc, params, label); return { queued: true }; }
    return { queued: false, error: String((e as Error)?.message ?? e) };
  }
}

/** Sends everything waiting, oldest first. Stops at the first network failure. */
export async function flush(): Promise<{ sent: number; left: number; error?: string }> {
  if (!supabase) return { sent: 0, left: pendingCount() };
  let q = read();
  let sent = 0;
  while (q.length) {
    const item = q[0];
    try {
      const { error } = await supabase.rpc(item.rpc, item.params);
      if (error && isNetworkError(error)) return { sent, left: q.length };
      // A refusal from the server (already recorded, closed day, permission) is final for this item.
      q = q.slice(1);
      write(q);
      sent++;
    } catch (e) {
      if (isNetworkError(e)) return { sent, left: q.length };
      q = q.slice(1); write(q); sent++;
    }
  }
  return { sent, left: 0 };
}
