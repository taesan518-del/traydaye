// Live test of saving, viewing and deleting trays against the LOCAL stack: real functions, real
// Storage, including Storage being down. Makes two members and deletes them at the end.
// Run from the repo root, on macOS: node e2e/api/trays.mjs
import { Buffer } from 'node:buffer';
import { execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const env = Object.fromEntries(
  readFileSync('.env.local', 'utf8').split('\n').filter((line) => /^[A-Z]/.test(line)).map((line) => line.split(/=(.*)/s).slice(0, 2)),
);
const URL_ = env.EXPO_PUBLIC_SUPABASE_URL;
const KEY = env.EXPO_PUBLIC_SUPABASE_ANON_KEY;
if (!/^http:\/\/(127\.0\.0\.1|localhost):/.test(URL_)) throw new Error('Refusing to run: not the local stack');

const { stripJpeg } = await import('../../supabase/functions/_shared/jpeg.ts');

let failures = 0;
function check(name, ok, detail) {
  console.log(`${ok ? 'ok  ' : 'FAIL'} - ${name}${ok ? '' : `: ${JSON.stringify(detail)}`}`);
  if (!ok) failures += 1;
}
const docker = (...args) => execFileSync('docker', args, { encoding: 'utf8' }).trim();
const sql = (query) => docker('exec', 'supabase_db_traydaye', 'psql', '-U', 'postgres', '-Atc', query);
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));
const until = async (test) => {
  for (let i = 0; i < 40; i += 1) {
    if (await test()) return true;
    await sleep(500);
  }
  return false;
};

async function call(path, token, body, method = 'POST') {
  const response = await fetch(URL_ + path, {
    method,
    headers: { apikey: KEY, Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await response.text();
  let data = text;
  try {
    data = JSON.parse(text);
  } catch {
    // Not JSON; keep the text.
  }
  return { status: response.status, data };
}
const fn = (name, token, body) => call(`/functions/v1/${name}`, token, body);

async function member(name) {
  const id = randomUUID();
  const email = `trays-${id}@example.test`;
  sql(`insert into auth.users (instance_id, id, email, email_confirmed_at, aud, role, confirmation_token, recovery_token, email_change_token_new, email_change, created_at, updated_at)
       values ('00000000-0000-0000-0000-000000000000', '${id}', '${email}', now(), 'authenticated', 'authenticated', '', '', '', '', now(), now());
       insert into public.profiles (id, display_name, friend_code) values ('${id}', '${name}', private.random_code(8))`);
  await call('/auth/v1/otp', KEY, { email, create_user: false });
  let otp;
  await until(async () => {
    const found = await (await fetch(`http://127.0.0.1:54324/api/v1/search?query=to:${email}`)).json();
    if (!found.messages?.length) return false;
    const message = await (await fetch(`http://127.0.0.1:54324/api/v1/message/${found.messages[0].ID}`)).json();
    otp = /\b\d{6}\b/.exec(message.Text)?.[0];
    return Boolean(otp);
  });
  const { data } = await call('/auth/v1/verify', KEY, { email, token: otp, type: 'email' });
  return { id, token: data.access_token };
}

// A 1080 x 1080 photo, stripped by the same code the app uses.
const dir = mkdtempSync(join(tmpdir(), 'trays-'));
const square = join(dir, 'square.jpg');
execFileSync('sips', ['-c', '1200', '1200', 'e2e/media/tray.jpg', '--out', square]);
execFileSync('sips', ['-z', '1080', '1080', square]);
const raw = new Uint8Array(readFileSync(square));
rmSync(dir, { recursive: true });
const clean = stripJpeg(raw).bytes;
const base64 = (bytes) => Buffer.from(bytes).toString('base64');
const PHOTO = base64(clean);
const today = new Date().toLocaleDateString('en-CA');
const month = `${today.slice(0, 8)}01`;

const stored = (id) => Number(sql(`select count(*) from storage.objects where bucket_id = 'tray-photos' and starts_with(name, '${id}/')`));
const files = (id) => Number(docker('exec', 'supabase_storage_traydaye', 'sh', '-c', `find / -path '*tray-photos*${id}*' -type f 2>/dev/null | wc -l`));
const total = async (who) => (await call('/rest/v1/rpc/my_log', who.token, { p_month: month })).data.total;
const save = (who, more = {}) =>
  fn('save-tray', who.token, { save_key: randomUUID(), category: 'exam', date: today, photo: PHOTO, ...more });

const storage = 'supabase_storage_traydaye';
const storageUp = () => until(async () => (await fetch(`${URL_}/storage/v1/status`)).status === 200);

const a = await member('Ana');
const b = await member('Bo');
const c = await member('Cy');
// Any member opening the app starts the sweep, so a third member's visits drive it here.
const swept = (test) => until(async () => (await fn('photo-urls', c.token, { tray_ids: [] })) && test());
try {
  // Refused before anything is stored
  check('signed out, saving is refused', (await fn('save-tray', KEY, { photo: PHOTO })).status === 401);
  check('a photo with metadata is refused', (await save(a, { photo: base64(raw) })).data.status === 'invalid_photo');
  check('so is one that is not a JPEG', (await save(a, { photo: base64(Buffer.from('not a photo')) })).data.status === 'invalid_photo');
  check('and one that is cut short', (await save(a, { photo: base64(clean.subarray(0, 5000)) })).data.status === 'invalid_photo');
  check('an unknown category is refused', (await save(a, { category: 'x' })).data.status === 'invalid_category');
  check('a day that does not exist is refused', (await save(a, { date: '2026-02-30' })).data.status === 'invalid_date');
  check('a future day is refused', (await save(a, { date: '2099-01-01' })).data.status === 'invalid_date');
  check('nothing was stored or logged', stored(a.id) === 0 && (await total(a)) === 0);

  // Save, and save again as a lost answer would
  const save_key = randomUUID();
  const twice = await Promise.all([save(a, { save_key }), save(a, { save_key })]);
  check('two copies of one save at once: one saves, the other is busy or gets the same tray',
    twice.some((r) => r.data.status === 'saved') && twice.every((r) => ['saved', 'busy'].includes(r.data.status)), twice);
  const again = await save(a, { save_key });
  const tray = again.data.tray_id;
  check('a retry returns the saved tray', again.data.status === 'saved', again);
  check('there is one tray and one photo', (await total(a)) === 1 && stored(a.id) === 1 && files(a.id) >= 1);

  // View
  const links = (await fn('photo-urls', a.token, { tray_ids: [tray] })).data;
  const photo = await fetch(URL_ + links.photos[0].path);
  const got = new Uint8Array(await photo.arrayBuffer());
  check('the owner gets a link to the photo', photo.status === 200 && Buffer.compare(got, clean) === 0);
  check('it carries no camera or location data', !/Exif|MADEUPCAMERA|made-up/.test(Buffer.from(got).toString('latin1')));
  check('it lasts 60 seconds', links.expires_in === 60);
  check('another member gets no link', (await fn('photo-urls', b.token, { tray_ids: [tray] })).data.photos.length === 0);
  check('signed out gets none', (await fn('photo-urls', KEY, { tray_ids: [tray] })).status === 401);
  const object = `/storage/v1/object/tray-photos/${a.id}/${tray}.jpg`;
  for (const [who, token] of [['the owner', a.token], ['another member', b.token], ['signed out', KEY]]) {
    check(`${who} cannot download directly`, (await call(object, token, undefined, 'GET')).status >= 400);
    check(`${who} cannot make a link`, (await call(object.replace('/object/', '/object/sign/'), token, { expiresIn: 9999 })).status >= 400);
    check(`${who} cannot list photos`, JSON.stringify((await call('/storage/v1/object/list/tray-photos', token, { prefix: a.id })).data) === '[]');
    check(`${who} cannot remove it from Storage`, (await call(object, token, undefined, 'DELETE')).status >= 400 && stored(a.id) === 1);
  }
  check('there is no public address', (await fetch(URL_ + object.replace('/object/', '/object/public/'))).status >= 400);

  // Delete
  await fn('delete-tray', b.token, { tray_id: tray });
  check('another member cannot delete it', (await total(a)) === 1 && stored(a.id) === 1);
  check('the owner can', (await fn('delete-tray', a.token, { tray_id: tray })).data.status === 'deleted');
  check('the total goes back down', (await total(a)) === 0);
  check('the photo file is gone', stored(a.id) === 0 && files(a.id) === 0);
  check('its old link no longer works', (await fetch(URL_ + links.photos[0].path)).status >= 400);
  check('deleting again is harmless', (await fn('delete-tray', a.token, { tray_id: tray })).data.status === 'deleted');

  // A late copy of a save must not bring a deleted tray back
  const replay = await save(a, { save_key });
  check('replaying the original save after deletion adds nothing', replay.data.status === 'deleted' && stored(a.id) === 0 && (await total(a)) === 0, replay);

  // Storage down
  const kept = (await save(a)).data.tray_id;
  const lost_key = randomUUID();
  await save(b);
  docker('stop', '-t', '1', storage);
  try {
    check('with Storage down, a save fails', (await save(a, { save_key: lost_key })).status >= 500);
    check('and nothing half-finished shows', (await total(a)) === 1);
    check('a deletion is not reported as done', (await fn('delete-tray', a.token, { tray_id: kept })).status >= 500);
    check('but the tray is hidden at once', (await total(a)) === 0);
    check('an account deletion is not reported as done', (await fn('delete-account', b.token, {})).status >= 500 && stored(b.id) === 1);
  } finally {
    docker('start', storage);
    await storageUp();
  }
  const retried = await save(a, { save_key: lost_key });
  check('once it is back, the same save works', ['saved'].includes(retried.data.status), retried);
  // Only the scheduled job from here: no request from any app.
  sql('select private.request_photo_sweep()');
  check('the scheduled sweep finishes the interrupted deletion by itself', await until(() => stored(a.id) === 1 && sql(`select count(*) from public.trays where owner_id = '${a.id}' and saved_at is not null`) === '1'));
  const claim = await call('/functions/v1/sweep-photos', KEY, { token: randomUUID() });
  check('nobody else can start it', claim.status === 401, claim);

  // Storage hangs: the upload gets no answer and could still arrive
  docker('pause', storage);
  let hung;
  try {
    hung = await save(a);
  } finally {
    docker('unpause', storage);
    await storageUp();
  }
  const waiting = () => JSON.parse(sql(`select public.account_photos('${a.id}')`)).uploading;
  check('a save with no answer from Storage fails', hung.status >= 500 && (await total(a)) === 1, hung);
  check('and account deletion would wait for the photo it may still leave', waiting() === true);
  // Ten minutes later it can no longer arrive.
  sql(`update public.trays set created_at = created_at - interval '11 minutes' where owner_id = '${a.id}' and not upload_settled`);
  check('until it can no longer arrive', waiting() === false);

  // Past the cutoff
  sql(`update public.trays set saved_at = now() - interval '25 hours', check_cutoff_at = now() - interval '1 hour' where owner_id = '${a.id}'`);
  check('after 24 hours without a check there is no link', (await fn('photo-urls', a.token, { tray_ids: [retried.data.tray_id] })).data.photos.length === 0);
  check('the photo is deleted', await swept(() => stored(a.id) === 0));
  check('and the log entry stays', (await total(a)) === 1);

  // Delete the account while a save is under way
  await Promise.all([save(a), save(a)]);
  const racing = [save(a), save(a)];
  const deleted = await fn('delete-account', a.token, {});
  await Promise.all(racing);
  check('deleting the account is confirmed', deleted.data.status === 'deleted', deleted);
  check('no photo of the account is left', await swept(() => stored(a.id) === 0 && files(a.id) === 0));
  check('no tray is left', sql(`select count(*) from public.trays where owner_id = '${a.id}'`) === '0');
} finally {
  check('an interrupted account deletion finishes on retry', (await fn('delete-account', b.token, {})).data.status === 'deleted');
  await fn('delete-account', c.token, {});
  sql(`delete from auth.users where id in ('${a.id}', '${b.id}', '${c.id}')`);
}
console.log(failures ? `${failures} failed` : 'all passed');
process.exit(failures ? 1 : 0);
