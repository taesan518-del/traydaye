import { admin, json, logFailure, readBody } from '../_shared/http.ts';
import { sweep } from '../_shared/photos.ts';

// The scheduled photo sweep (docs/data-model.md, Storage > Deletion). Every five minutes the
// database checks for photos that should be gone and, if there are any, calls this with a one-time
// token it has just made. Without a valid token nothing happens, and nothing about photos is
// ever returned.

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

Deno.serve(async (req) => {
  const token = (await readBody(req))?.token;
  if (typeof token !== 'string' || !UUID.test(token)) return json(401, { error: 'unauthorized' });
  const { data, error } = await admin.rpc('claim_photo_sweep', { p_token: token });
  if (error) logFailure('claim_photo_sweep', error);
  if (data !== true) return json(401, { error: 'unauthorized' });
  try {
    await sweep();
    return json(200, { status: 'done' });
  } catch (error) {
    logFailure('sweep', error);
    return json(500, { error: 'server_error' });
  }
});
