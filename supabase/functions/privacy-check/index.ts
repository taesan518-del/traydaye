import { encodeBase64 } from 'jsr:@std/encoding@1/base64';

import { checkPhoto, countdown, DEFAULT_MODEL, GEMINI_URL, type Verdict } from '../_shared/gemini.ts';
import { admin, json, logFailure, readBody, url } from '../_shared/http.ts';
import { photos, removePhotos, settle } from '../_shared/photos.ts';

// Checks one photo with Gemini (docs/privacy-rules.md, Upload and privacy check).
//
// Only the database starts this, when a tray is saved and for each retry. { claim } is a random
// one-time value it has just made; without it nothing happens. The photo is found on the server
// side, and the answer says nothing about the result.
//
// If anything goes wrong, the attempt is recorded as failed, or times out by itself. Either way
// the photo stays unchecked: private to its owner, and deleted 24 hours after saving.

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const model = Deno.env.get('GEMINI_MODEL') || DEFAULT_MODEL;
// Automated tests stand in for Gemini on the local stack. Anywhere else the setting is ignored.
const isLocal = url.startsWith('http://kong:');
const geminiUrl = (isLocal && Deno.env.get('GEMINI_TEST_URL')) || GEMINI_URL;

const failed = (code: string): Verdict => ({ result: 'error', reasons: [], code });

/**
 * Sends the photo to Gemini, unless its tray or account is being deleted or its time is up.
 * start_send says how long is left, and deletion can't begin until end_send, or five seconds after
 * that time. The request is ready before asking, and the time is read again as it is sent.
 */
async function send(claim: string, photo: string): Promise<Verdict> {
  let started = false;
  try {
    return await checkPhoto(photo, {
      key: Deno.env.get('GEMINI_API_KEY'),
      model,
      url: geminiUrl,
      mayStart: async () => {
        started = true;
        // Counted from before the question, so it is never later than the database's own deadline.
        const sinceAsking = countdown(0);
        const { data: left, error } = await admin.rpc('start_send', { p_claim: claim });
        if (error) logFailure('start_send', error);
        return !error && typeof left === 'number' ? () => left + sinceAsking() : null;
      },
    });
  } finally {
    if (started) {
      const { error: endError } = await admin.rpc('end_send', { p_claim: claim });
      if (endError) logFailure('end_send', endError);
    }
  }
}

Deno.serve(async (req) => {
  const claim = (await readBody(req))?.claim;
  if (typeof claim !== 'string' || !UUID.test(claim)) return json(401, { error: 'unauthorized' });

  try {
    const { data: path, error } = await admin.rpc('claim_check', { p_claim: claim });
    if (error) throw error;
    if (typeof path !== 'string') return json(401, { error: 'unauthorized' });

    const started = Date.now();
    const { data: photo, error: readError } = await photos.download(path);
    if (readError) logFailure('read_photo', readError);
    const verdict = photo
      ? await send(claim, encodeBase64(new Uint8Array(await photo.arrayBuffer())))
      : failed('no_photo');
    if (verdict.result === 'error') logFailure('check_photo', { code: verdict.code });

    const { data: recorded, error: finishError } = await admin.rpc('finish_check', {
      p_claim: claim,
      p_result: verdict.result,
      p_reasons: verdict.reasons,
      p_model: model,
      p_duration_ms: Date.now() - started,
    });
    if (finishError) throw finishError;
    // From here the photo has no link. If removing it fails, the scheduled sweep does it.
    if (recorded === 'unsafe' && (await removePhotos([path]))) await settle();
    return json(200, { status: 'done' });
  } catch (error) {
    logFailure('privacy_check', error);
    return json(500, { error: 'server_error' });
  }
});
