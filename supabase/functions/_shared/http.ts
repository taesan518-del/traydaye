import { createClient, type SupabaseClient, type User } from 'npm:@supabase/supabase-js@2';

import { refusedToken } from './auth.ts';
import { networkOf } from './network.ts';

// Shared helpers for TrayDaye Edge Functions.
// Never log request bodies, headers, emails, codes or tokens (docs/privacy-rules.md).

export const url = Deno.env.get('SUPABASE_URL') ?? '';
const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');

if (!url || !serviceKey) {
  throw new Error('SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY must be set');
}

/** Service-role client. The key stays in Edge Function secrets (rule 1). */
export const admin: SupabaseClient = createClient(url, serviceKey, {
  auth: { persistSession: false, autoRefreshToken: false },
});

export function json(status: number, body: Record<string, unknown>): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' },
  });
}

/** The bearer token from the Authorization header, if any. */
export function bearerToken(req: Request): string | null {
  const header = req.headers.get('Authorization') ?? '';
  const token = header.startsWith('Bearer ') ? header.slice('Bearer '.length) : '';
  return token || null;
}

/**
 * The caller, from their verified access token. Self is always taken from here, never from the body.
 * Null when Auth refuses the token. Throws, which the app sees as a failure to retry, when Auth
 * couldn't be asked: nobody should be told to sign in again because Auth was down for a moment.
 */
export async function callerFrom(req: Request): Promise<User | null> {
  const token = bearerToken(req);
  if (!token) return null;
  const { data, error } = await admin.auth.getUser(token);
  if (!error) return data.user;
  if (refusedToken(error.status)) return null;
  throw error;
}

/** A keyed hash of the network a request came from. The address itself is never stored or logged. */
export async function networkKey(req: Request): Promise<string> {
  const encoder = new TextEncoder();
  const key = await crypto.subtle.importKey('raw', encoder.encode(serviceKey), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const network = networkOf((name) => req.headers.get(name));
  const signature = await crypto.subtle.sign('HMAC', key, encoder.encode(`network:${network}`));
  return Array.from(new Uint8Array(signature), (byte) => byte.toString(16).padStart(2, '0')).join('');
}

/** Answers 500, and logs only the step and code, if anything the handler doesn't catch goes wrong. */
export function guarded(step: string, handler: (req: Request) => Promise<Response>) {
  return async (req: Request): Promise<Response> => {
    try {
      return await handler(req);
    } catch (error) {
      logFailure(step, error);
      return json(500, { error: 'server_error' });
    }
  };
}

/** Reads a small JSON object body, or returns null. */
export async function readBody(req: Request, maxBytes = 2048): Promise<Record<string, unknown> | null> {
  if (req.method !== 'POST') return null;
  const text = await req.text();
  if (text.length > maxBytes) return null;
  try {
    const parsed: unknown = JSON.parse(text);
    return parsed && typeof parsed === 'object' && !Array.isArray(parsed)
      ? (parsed as Record<string, unknown>)
      : null;
  } catch {
    return null;
  }
}

/** Logs a failure by step name and error code only. */
export function logFailure(step: string, error: unknown): void {
  const code = (error as { code?: unknown } | null)?.code;
  console.error(JSON.stringify({ step, code: typeof code === 'string' ? code : 'unknown' }));
}
