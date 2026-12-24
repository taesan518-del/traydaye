import { admin, callerFrom, guarded, json, logFailure, readBody } from '../_shared/http.ts';
import { photos, sweepLater } from '../_shared/photos.ts';

// Short-lived links to the caller's own photos (docs/data-model.md, Storage).
//
// { tray_ids: [at most 50] } -> { photos: [{ tray_id, path }], expires_in: 60 }
// IDs that are missing, someone else's, being deleted or past their cutoff are left out. `path` is
// relative to the project URL the app already has, because locally this function knows the
// gateway by another name.

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const EXPIRES_IN = 60;
const MAX_IDS = 50;
// viewable_photos leaves two minutes before a cutoff: this, the link's 60 seconds, and a margin.
const MAX_SIGNING_MS = 30_000;

Deno.serve(guarded('photo_urls', async (req) => {
  const caller = await callerFrom(req);
  if (!caller) return json(401, { error: 'unauthorized' });
  const body = await readBody(req, 4096);
  const ids = body?.tray_ids;
  if (!Array.isArray(ids) || ids.length > MAX_IDS || !ids.every((id) => typeof id === 'string' && UUID.test(id))) {
    return json(400, { error: 'bad_request' });
  }

  const asked = Date.now();
  try {
    const { data, error } = await admin.rpc('viewable_photos', { p_user_id: caller.id, p_tray_ids: ids });
    if (error) throw error;
    const viewable = (data ?? []) as { tray_id: string; path: string }[];
    if (viewable.length === 0) return json(200, { photos: [], expires_in: EXPIRES_IN });

    const { data: signed, error: signError } = await photos.createSignedUrls(
      viewable.map((photo) => photo.path),
      EXPIRES_IN,
    );
    if (signError) throw signError;
    if (Date.now() - asked > MAX_SIGNING_MS) throw { code: 'slow_signing' };
    const links = new Map((signed ?? []).filter((link) => link.signedUrl).map((link) => [link.path, link.signedUrl]));
    return json(200, {
      photos: viewable.flatMap(({ tray_id, path }) => {
        const link = links.get(path);
        if (!link) return [];
        const url = new URL(link);
        return [{ tray_id, path: url.pathname + url.search }];
      }),
      expires_in: EXPIRES_IN,
    });
  } catch (error) {
    logFailure('photo_urls', error);
    return json(500, { error: 'server_error' });
  } finally {
    sweepLater();
  }
}));
