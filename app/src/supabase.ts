import { createClient } from '@supabase/supabase-js';

const url = import.meta.env.VITE_SUPABASE_URL as string | undefined;
const anon = import.meta.env.VITE_SUPABASE_ANON_KEY as string | undefined;

export const configured = Boolean(url && anon);

export const supabase = configured
  ? createClient(url!, anon!, { auth: { persistSession: true, autoRefreshToken: true } })
  : null;

// Reps log in with their code; Supabase Auth needs an email, so the code maps to an internal address.
export const repEmail = (code: string) => `${code.trim().toLowerCase()}@reps.etoile.local`;
