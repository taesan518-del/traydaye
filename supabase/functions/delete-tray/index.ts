import { admin, callerFrom, guarded, json, logFailure, readBody } from '../_shared/http.ts';
import { beginDeletion, removePhotos, settle, sweepLater } from '../_shared/photos.ts';

// Deletes one of the caller's trays and its photo (docs/privacy-rules.md, Deletion).
//
// { tray_id } -> { status: deleted } only once the photo and the row are both confirmed gone.
// A tray that is missing or belongs to someone else also answers deleted, because for the caller
// there is no such tray. If the photo can't be removed now, the tray stays hidden, the answer is an
// error, and both a retry and the sweep finish the job. If the photo is on its way to Gemini, the
// deletion begins when that is over, a few seconds at most.
//
// If the entry has been retaken, on this phone or another, tray_id may be an earlier ID of it. The
// entry is deleted as it is now, with every photo it ever had.

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

Deno.serve(guarded('delete_tray', async (req) => {
  const caller = await callerFrom(req);
  if (!caller) return json(401, { error: 'unauthorized' });
  const body = await readBody(req);
  const trayId = body?.tray_id;
  if (typeof trayId !== 'string' || !UUID.test(trayId)) return json(400, { error: 'bad_request' });

  try {
    const entry = { p_user_id: caller.id, p_tray_id: trayId };
    await beginDeletion(() => admin.rpc('begin_tray_deletion', entry));
    const leftovers = async () => {
      const { data, error } = await admin.rpc('entry_leftovers', entry);
      if (error || !Array.isArray(data)) throw error ?? new Error('no answer');
      return data as string[];
    };
    const paths = await leftovers();
    if (!(await removePhotos(paths))) return json(500, { error: 'server_error' });
    await settle();
    if ((await leftovers()).length > 0) return json(500, { error: 'server_error' });
    return json(200, { status: 'deleted' });
  } catch (error) {
    logFailure('delete_tray', error);
    return json(500, { error: 'server_error' });
  } finally {
    sweepLater();
  }
}));
