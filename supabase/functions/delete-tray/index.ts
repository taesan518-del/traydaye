import { admin, callerFrom, json, logFailure, readBody } from '../_shared/http.ts';
import { removePhotos, settle, sweepLater, waitUntil } from '../_shared/photos.ts';

// Deletes one of the caller's trays and its photo (docs/privacy-rules.md, Deletion).
//
// { tray_id } -> { status: deleted } only once the photo and the row are both confirmed gone.
// A tray that is missing or belongs to someone else also answers deleted, because for the caller
// there is no such tray. If the photo can't be removed now, the tray stays hidden, the answer is an
// error, and both a retry and the sweep finish the job.

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

Deno.serve(async (req) => {
  const caller = await callerFrom(req);
  if (!caller) return json(401, { error: 'unauthorized' });
  const body = await readBody(req);
  const trayId = body?.tray_id;
  if (typeof trayId !== 'string' || !UUID.test(trayId)) return json(400, { error: 'bad_request' });

  try {
    const { data: path, error } = await admin.rpc('begin_tray_deletion', {
      p_user_id: caller.id,
      p_tray_id: trayId,
    });
    if (error) throw error;
    if (typeof path !== 'string') return json(200, { status: 'deleted' });

    if (!(await removePhotos([path]))) return json(500, { error: 'server_error' });
    // The row stays while the photo is being sent for its check, a few seconds at most.
    const gone = await waitUntil(async () => {
      await settle();
      const { data: left, error: leftError } = await admin.rpc('tray_exists', { p_tray_id: trayId });
      if (leftError) throw leftError;
      return left === false;
    });
    if (!gone) return json(500, { error: 'server_error' });
    return json(200, { status: 'deleted' });
  } catch (error) {
    logFailure('delete_tray', error);
    return json(500, { error: 'server_error' });
  } finally {
    sweepLater();
  }
});
