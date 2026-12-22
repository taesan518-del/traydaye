import { createClient, type SupabaseClient, type User } from 'npm:@supabase/supabase-js@2';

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

/** The caller, from their verified access token. Self is always taken from here, never from the body. */
export async function callerFrom(req: Request): Promise<User | null> {
  const token = bearerToken(req);
  if (!token) return null;
  const { data, error } = await admin.auth.getUser(token);
  if (error || !data.user) return null;
  return data.user;
}

// Keys the rate-limit hash. A dedicated secret can be set; otherwise the service key is used,
// which is equally private. Either way the raw IP is never stored.
const rateLimitSecret = Deno.env.get('INVITE_RATE_LIMIT_SECRET') ?? serviceKey;

/**
 * The caller's network address as the gateway saw it, as a keyed hash. Uses x-real-ip, set by the
 * gateway, or else the last x-forwarded-for entry, which the gateway appends. Earlier entries
 * come from the client and can be forged, so they are ignored.
 */
export async function clientKey(req: Request): Promise<string> {
  const forwarded = (req.headers.get('x-forwarded-for') ?? '').split(',').map((part) => part.trim());
  const ip = req.headers.get('x-real-ip')?.trim() || forwarded[forwarded.length - 1] || 'unknown';
  const key = await crypto.subtle.importKey(
    'raw',
    new TextEncoder().encode(rateLimitSecret),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const signature = await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(`invite:${ip}`));
  return Array.from(new Uint8Array(signature), (byte) => byte.toString(16).padStart(2, '0')).join('');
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
