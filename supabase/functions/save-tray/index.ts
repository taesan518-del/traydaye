import { decodeBase64 } from 'jsr:@std/encoding@1/base64';

import { admin, callerFrom, json, logFailure, readBody } from '../_shared/http.ts';
import { isCleanPhoto, MAX_PHOTO_BYTES } from '../_shared/jpeg.ts';
import { photos, removePhotos, settle, sweepLater } from '../_shared/photos.ts';

// Saves one tray to the caller's private log (docs/data-model.md, trays and Storage).
//
// { save_key, category, date, photo } -> { status: saved, tray_id }
//   photo: base64 JPEG, 1080 x 1080, at most 1 MB, with no metadata. Checked before it is stored.
//   save_key: one UUID per tray the member is saving. Repeating a request with the same key never
//             adds a second tray, so the app can retry when an answer is lost.
// Other answers: { status: busy | deleted | invalid_photo | invalid_category | invalid_date }, or
// an error if nothing was saved.
//
// A tray appears in the log only after its photo is stored. If anything fails in between, the
// photo is removed, and the reservation with it.

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const DATE = /^\d{4}-\d{2}-\d{2}$/;
const MAX_BODY = Math.ceil((MAX_PHOTO_BYTES * 4) / 3) + 1024;
const UPLOAD_TIMEOUT_MS = 30_000;

type Reserved =
  | { status: 'reserved' | 'saved'; tray_id: string }
  | { status: 'busy' | 'deleted' | 'not_member' | 'invalid_category' | 'invalid_date' };

function decode(value: unknown): Uint8Array | null {
  if (typeof value !== 'string') return null;
  try {
    return decodeBase64(value);
  } catch {
    return null;
  }
}

function realDate(value: unknown): string | null {
  if (typeof value !== 'string' || !DATE.test(value)) return null;
  const parsed = new Date(`${value}T00:00:00Z`);
  return !Number.isNaN(parsed.getTime()) && parsed.toISOString().startsWith(value) ? value : null;
}

/** True once the photo is stored. After a timeout it may still arrive; the sweep removes it. */
async function store(path: string, photo: Uint8Array): Promise<boolean> {
  let timer: number | undefined;
  const timeout = new Promise<false>((resolve) => {
    timer = setTimeout(() => resolve(false), UPLOAD_TIMEOUT_MS);
  });
  const upload = photos
    .upload(path, photo, { contentType: 'image/jpeg', cacheControl: '0', upsert: false })
    .then(({ error }) => {
      if (error) logFailure('upload', error);
      return !error;
    });
  try {
    return await Promise.race([upload, timeout]);
  } finally {
    clearTimeout(timer);
  }
}

Deno.serve(async (req) => {
  const caller = await callerFrom(req);
  if (!caller) return json(401, { error: 'unauthorized' });

  const body = await readBody(req, MAX_BODY);
  if (!body) return json(400, { error: 'bad_request' });
  const { save_key: saveKey, category } = body;
  if (typeof saveKey !== 'string' || !UUID.test(saveKey)) return json(400, { error: 'bad_request' });
  const date = realDate(body.date);
  if (!date) return json(200, { status: 'invalid_date' });
  const photo = decode(body.photo);
  if (!photo || !isCleanPhoto(photo)) return json(200, { status: 'invalid_photo' });

  try {
    const { data, error } = await admin.rpc('reserve_tray', {
      p_user_id: caller.id,
      p_save_key: saveKey,
      p_category: typeof category === 'string' ? category : null,
      p_date: date,
    });
    if (error) throw error;
    const reserved = data as Reserved;
    if (reserved.status === 'not_member') return json(403, { error: 'not_member' });
    if (reserved.status !== 'reserved') return json(200, reserved);

    const trayId = reserved.tray_id;
    const path = `${caller.id}/${trayId}.jpg`;
    let saved = false;
    try {
      if (await store(path, photo)) {
        const finished = await admin.rpc('finish_tray', { p_user_id: caller.id, p_tray_id: trayId });
        if (finished.error) throw finished.error;
        saved = finished.data === true;
      }
    } finally {
      if (!saved) {
        // abandon_tray leaves a saved tray alone, in case finish_tray worked but its answer was
        // lost. Only a tray that is really abandoned loses its photo.
        const { data: abandoned, error: abandonError } = await admin.rpc('abandon_tray', { p_tray_id: trayId });
        if (abandonError) logFailure('abandon_tray', abandonError);
        else if (abandoned === true && (await removePhotos([path]))) await settle();
      }
    }
    if (!saved) return json(500, { error: 'server_error' });
    return json(200, { status: 'saved', tray_id: trayId });
  } catch (error) {
    logFailure('save_tray', error);
    return json(500, { error: 'server_error' });
  } finally {
    sweepLater();
  }
});
