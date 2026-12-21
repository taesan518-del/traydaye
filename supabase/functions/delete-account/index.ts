import { admin, callerFrom, json, logFailure } from '../_shared/http.ts';

// Deletes the caller's account (docs/privacy-rules.md, Deletion).
//
// 1. Freeze: set profiles.deleting_at and cancel pending analytics. From here RLS denies the
//    account everything, even with an unexpired token.
// 2. Remove the Auth user. This revokes every session and cascades to the profile, the used
//    invite and the outbox.
//
// Not needed yet, and required before the slices that add them ship: purging the account's
// Storage prefix, tallying reports, and deleting the PostHog person (no events are sent yet,
// because there is no emitter).
//
// Safe to run more than once. If step 2 fails the account stays frozen, the app can retry, and
// the cleanup job finishes it after an hour.

Deno.serve(async (req) => {
  if (req.method !== 'POST') return json(405, { error: 'method_not_allowed' });

  const caller = await callerFrom(req);
  if (!caller) return json(401, { error: 'unauthorized' });

  const { error: freezeError } = await admin.rpc('begin_account_deletion', { p_user_id: caller.id });
  if (freezeError) {
    logFailure('freeze', freezeError);
    return json(500, { error: 'server_error' });
  }

  const { error: deleteError } = await admin.auth.admin.deleteUser(caller.id);
  if (deleteError && deleteError.status !== 404) {
    logFailure('delete_user', deleteError);
    return json(500, { error: 'server_error' });
  }

  return json(200, { status: 'deleted' });
});
