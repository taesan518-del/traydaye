import { decodeBase64 } from 'jsr:@std/encoding@1/base64';

import { isDisplayablePhoto } from '../_shared/drawable.ts';
import { admin, callerFrom, guarded, json, logFailure, readBody, url } from '../_shared/http.ts';
import { MAX_PHOTO_BYTES } from '../_shared/jpeg.ts';
import { removePhotos, settle, storePhoto, sweepLater } from '../_shared/photos.ts';

// Saves one tray to the caller's private log (docs/data-model.md, trays and Storage).
//
// { save_key, category, date, photo, app_version, platform, retake_of? } -> { status: saved, tray_id }
//   photo: base64 JPEG, 1080 x 1080, at most 1 MB, with no metadata, that can be displayed.
//          Checked before it is stored.
//   save_key: one UUID per tray the member is saving. Repeating a request with the same key never
//             adds a second tray, so the app can retry when an answer is lost.
//   retake_of: the tray whose photo was deleted by the privacy rules. The new photo takes over that
//              log entry, with its date, category and time, whatever category and date say.
// Other answers: { status: busy | deleted | not_retakeable | invalid_photo | invalid_category | invalid_date |
// invalid_client }, or an error if nothing was saved.
//
// finish_tray saves the tray, queues its `log` event and starts its privacy check together.
//
// A tray appears in the log only after its photo is stored. If anything fails in between, the
// photo is removed, and the reservation with it. An upload that is
// still running somewhere is refused by the database when it tries to complete.

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const DATE = /^\d{4}-\d{2}-\d{2}$/;
const MAX_BODY = Math.ceil((MAX_PHOTO_BYTES * 4) / 3) + 1024;

type Reserved =
  | { status: 'reserved' | 'saved'; tray_id: string }
  | { status: 'busy' | 'deleted' | 'not_retakeable' | 'not_member' | 'invalid_category' | 'invalid_date' };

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

Deno.serve(guarded('save_tray', async (req) => {
  const caller = await callerFrom(req);
  if (!caller) return json(401, { error: 'unauthorized' });

  const body = await readBody(req, MAX_BODY);
  if (!body) return json(400, { error: 'bad_request' });
  const { save_key: saveKey, category, retake_of: retakeOf } = body;
  if (typeof saveKey !== 'string' || !UUID.test(saveKey)) return json(400, { error: 'bad_request' });
  if (retakeOf !== undefined && (typeof retakeOf !== 'string' || !UUID.test(retakeOf))) {
    return json(400, { error: 'bad_request' });
  }
  const date = realDate(body.date);
  if (!date) return json(200, { status: 'invalid_date' });
  const photo = decode(body.photo);
  if (!photo || !isDisplayablePhoto(photo)) return json(200, { status: 'invalid_photo' });

  const client = {
    p_app_version: typeof body.app_version === 'string' ? body.app_version : '',
    p_platform: typeof body.platform === 'string' ? body.platform : '',
  };

  try {
    const { data: known, error: clientError } = await admin.rpc('is_known_client', client);
    if (clientError) throw clientError;
    if (known !== true) return json(200, { status: 'invalid_client' });

    // Before any photo can exist, so the scheduled jobs always know where to call.
    const { error: registerError } = await admin.rpc('register_photo_sweeper', { p_project_url: url });
    if (registerError) throw registerError;

    const { data, error } = await admin.rpc('reserve_tray', {
      p_user_id: caller.id,
      p_save_key: saveKey,
      p_category: typeof category === 'string' ? category : null,
      p_date: date,
      p_retake_of: retakeOf ?? null,
    });
    if (error) throw error;
    const reserved = data as Reserved;
    if (reserved.status === 'not_member') return json(403, { error: 'not_member' });
    if (reserved.status !== 'reserved') return json(200, reserved);

    const trayId = reserved.tray_id;
    const path = `${caller.id}/${trayId}.jpg`;
    let saved = false;
    let gone = false;
    try {
      if (await storePhoto(path, photo)) {
        const finished = await admin.rpc('finish_tray', {
          p_user_id: caller.id,
          p_tray_id: trayId,
          ...client,
        });
        if (finished.error) throw finished.error;
        saved = finished.data === true;
      }
    } finally {
      if (!saved) {
        // abandon_tray leaves a saved tray alone, in case finish_tray worked but its answer was
        // lost. Only a tray that is really abandoned loses its photo.
        const { data: abandoned, error: abandonError } = await admin.rpc('abandon_tray', { p_tray_id: trayId });
        if (abandonError) logFailure('abandon_tray', abandonError);
        else if (abandoned === true) {
          if (await removePhotos([path])) await settle();
          if (retakeOf) {
            // Deleted, or retaken on another phone, during the upload: trying again can't work.
            const { data: open, error: openError } = await admin.rpc('is_retakeable', { p_user_id: caller.id, p_tray_id: retakeOf });
            if (openError) logFailure('is_retakeable', openError);
            gone = open === false;
          }
        }
      }
    }
    if (gone) return json(200, { status: 'not_retakeable' });
    if (!saved) return json(500, { error: 'server_error' });
    return json(200, { status: 'saved', tray_id: trayId });
  } catch (error) {
    logFailure('save_tray', error);
    return json(500, { error: 'server_error' });
  } finally {
    sweepLater();
  }
}));
