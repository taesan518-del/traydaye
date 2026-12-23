import { admin, bearerToken, json, logFailure } from '../_shared/http.ts';
import { removePhotos, sweepLater, waitUntil } from '../_shared/photos.ts';

// Deletes the caller's account (docs/privacy-rules.md, Deletion).
//
// 1. Freeze (begin_account_deletion): record the deletion intent, freeze the profile if there is
//    one, cancel pending analytics and revoke every session. From here the account can't join,
//    can't see its name and can't refresh its token.
// 2. Close any upload under way, so that it can no longer complete, then remove every photo under
//    the account's prefix and confirm none are left. Wait for a photo that is being checked.
// 3. Remove the Auth user. This cascades to the profile, the used invite, the trays and the outbox.
// 4. Answer { status: deleted } only after confirming the Auth user is gone (Codex finding 3).
//    Anything else is an error, and the app says deletion is unconfirmed.
//
// Retries: after step 1 the caller's session is revoked, so Auth no longer accepts their access
// token, and after step 3 the user no longer exists. The gateway has already verified the token's
// signature and expiry (verify_jwt is on for this function), so its subject is trusted to:
//   - answer deleted if that user no longer exists, and
//   - finish a deletion that user already started.
// It is never used to start a deletion. That needs a token Auth still accepts.
//
// Not needed yet, and required before the slices that add them ship: tallying reports, and
// deleting the PostHog person (no events are sent yet, because there is no emitter). If step 2 or 3
// fails the account stays frozen, the app can retry, and the cleanup job finishes it after an hour.
// That job never removes an account whose photos are still stored; the photo sweep clears those.

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** The `sub` claim of a token the gateway has verified. */
function subject(token: string): string | null {
  try {
    const payload = token.split('.')[1] ?? '';
    const decoded = JSON.parse(atob(payload.replace(/-/g, '+').replace(/_/g, '/')));
    const sub = typeof decoded?.sub === 'string' ? decoded.sub : null;
    return sub && UUID.test(sub) ? sub : null;
  } catch {
    return null;
  }
}

type Lookup = 'exists' | 'gone' | 'error';

async function lookUp(userId: string): Promise<Lookup> {
  const { data, error } = await admin.auth.admin.getUserById(userId);
  if (error) return error.status === 404 ? 'gone' : 'error';
  return data.user ? 'exists' : 'gone';
}

const MAX_BATCHES = 50;

/** True once the frozen account has no photos. account_photos also closes uploads under way. */
async function purgePhotos(userId: string): Promise<boolean> {
  for (let batch = 0; batch < MAX_BATCHES; batch += 1) {
    const { data, error } = await admin.rpc('account_photos', { p_user_id: userId });
    if (error) {
      logFailure('account_photos', error);
      return false;
    }
    const paths = (data ?? []) as string[];
    if (paths.length === 0) return true;
    if (!(await removePhotos(paths))) return false;
  }
  return false;
}

Deno.serve(async (req) => {
  if (req.method !== 'POST') return json(405, { error: 'method_not_allowed' });

  const token = bearerToken(req);
  if (!token) return json(401, { error: 'unauthorized' });

  let userId: string;
  const { data: current } = await admin.auth.getUser(token);
  if (current?.user) {
    userId = current.user.id;
  } else {
    const sub = subject(token);
    if (!sub) return json(401, { error: 'unauthorized' });
    const found = await lookUp(sub);
    if (found === 'gone') return json(200, { status: 'deleted' });
    if (found === 'error') return json(500, { error: 'server_error' });
    const { data: pending, error } = await admin.rpc('account_deletion_pending', { p_user_id: sub });
    if (error) {
      logFailure('pending_check', error);
      return json(500, { error: 'server_error' });
    }
    if (pending !== true) return json(401, { error: 'unauthorized' });
    userId = sub;
  }

  const { error: freezeError } = await admin.rpc('begin_account_deletion', { p_user_id: userId });
  if (freezeError) {
    logFailure('freeze', freezeError);
    return json(500, { error: 'server_error' });
  }

  if (!(await purgePhotos(userId))) {
    sweepLater();
    return json(500, { error: 'server_error' });
  }

  // The frozen account can't start another check. One already with Gemini ends within seconds.
  const quiet = await waitUntil(async () => {
    const { data: sending, error } = await admin.rpc('account_is_sending', { p_user_id: userId });
    if (error) logFailure('account_is_sending', error);
    return !error && sending === false;
  });
  if (!quiet) return json(500, { error: 'server_error' });

  const { error: deleteError } = await admin.auth.admin.deleteUser(userId);
  if (deleteError && deleteError.status !== 404) {
    logFailure('delete_user', deleteError);
    return json(500, { error: 'server_error' });
  }

  const after = await lookUp(userId);
  if (after !== 'gone') {
    logFailure('confirm_deleted', { code: after });
    return json(500, { error: 'server_error' });
  }
  sweepLater();
  return json(200, { status: 'deleted' });
});
