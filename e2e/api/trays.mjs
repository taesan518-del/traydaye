// Live test of saving, viewing and deleting trays against the LOCAL stack: real functions, real
// Storage, including Storage being down. Gemini is made up. Makes its own members and deletes them.
// Run from the repo root, on macOS, with the functions started for tests in another terminal:
//   supabase functions serve --env-file e2e/fake-gemini.env
//   node e2e/api/trays.mjs
import { Buffer } from 'node:buffer';
import { execFileSync, spawn } from 'node:child_process';
import { randomInt, randomUUID } from 'node:crypto';
import { createServer } from 'node:http';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

import jpeg from 'jpeg-js';

const env = Object.fromEntries(
  readFileSync('.env.local', 'utf8').split('\n').filter((line) => /^[A-Z]/.test(line)).map((line) => line.split(/=(.*)/s).slice(0, 2)),
);
const URL_ = env.EXPO_PUBLIC_SUPABASE_URL;
const KEY = env.EXPO_PUBLIC_SUPABASE_ANON_KEY;
if (!/^http:\/\/(127\.0\.0\.1|localhost):/.test(URL_)) throw new Error('Refusing to run: not the local stack');

const functions = 'supabase_edge_runtime_traydaye';
let fakeUrl = '';
try {
  fakeUrl = execFileSync('docker', ['exec', functions, 'printenv', 'GEMINI_TEST_URL'], { encoding: 'utf8' }).trim();
} catch {
  // Not set, so photos would go to Google.
}
if (!fakeUrl.endsWith(':54399')) throw new Error('Refusing to run: start the functions with --env-file e2e/fake-gemini.env');

// Gemini, made up. `gemini.answer` decides what it says next, but only about this run's own photo.
// Anyone else's photo in the local database gets no answer, so it stays as it was: unchecked.
const clearAnswer = { face: false, screen: false, name: false, xray: false, patient_document: false, can_assess: true };
const gemini = { answer: 'down', requests: [] };
const fake = createServer((request, response) => {
  let text = '';
  request.on('data', (chunk) => (text += chunk));
  request.on('end', () => {
    if (!text.includes(PHOTO)) {
      response.writeHead(503).end();
      return;
    }
    gemini.requests.push({ path: request.url, text });
    if (gemini.answer === 'hang') return;
    if (gemini.answer === 'down') {
      response.writeHead(503).end();
      return;
    }
    const answer = gemini.answer === 'garbage' ? 'Looks safe to me!' : JSON.stringify({ ...clearAnswer, ...gemini.answer });
    response.writeHead(200, { 'content-type': 'application/json' });
    response.end(JSON.stringify({ candidates: [{ finishReason: 'STOP', content: { parts: [{ text: answer }] } }] }));
  });
});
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
       insert into public.profiles (id, first_name, last_name, username, friend_code) values ('${id}', '${name}', 'Test', 't' || left(replace('${id}', '-', ''), 19), private.random_code(8))`);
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
const base64 = (bytes) => Buffer.from(bytes).toString('base64');
const plain = stripJpeg(raw).bytes;
// This run's own version of it, unlike any photo already stored.
const pixels = jpeg.decode(plain, { useTArray: true });
for (let i = 0; i < 4000; i += 1) pixels.data[i] = randomInt(256);
const clean = stripJpeg(new Uint8Array(jpeg.encode(pixels, 80).data)).bytes;
const PHOTO = base64(clean);
await new Promise((resolve) => fake.listen(54399, resolve));
const today = new Date().toLocaleDateString('en-CA');
const month = `${today.slice(0, 8)}01`;

const stored = (id) => Number(sql(`select count(*) from storage.objects where bucket_id = 'tray-photos' and starts_with(name, '${id}/')`));
const files = (id) => Number(docker('exec', 'supabase_storage_traydaye', 'sh', '-c', `find /mnt -path '*tray-photos*${id}*' -type f 2>/dev/null | wc -l`));
const total = async (who) => (await call('/rest/v1/rpc/my_log', who.token, { p_month: month })).data.total;
const save = (who, more = {}) =>
  fn('save-tray', who.token, { save_key: randomUUID(), category: 'exam', date: today, photo: PHOTO, app_version: '1.0.0', platform: 'ios', ...more });

const storage = 'supabase_storage_traydaye';
const storageUp = () => until(async () => (await fetch(`${URL_}/storage/v1/status`)).status === 200);

/** Starts a real upload inside the Storage container and stops half-way until `finish` is called. */
async function slowUpload(path) {
  const script = `
    const photo = Buffer.from(process.argv[1], 'base64');
    const req = require('http').request({ host: '127.0.0.1', port: 5000, method: 'POST', path: '/object/tray-photos/${path}',
      headers: { authorization: 'Bearer ' + process.env.SERVICE_KEY, 'content-type': 'image/jpeg', 'content-length': photo.length } },
      (res) => { res.resume(); res.on('end', () => { console.log('status ' + res.statusCode); process.exit(0); }); });
    req.on('error', () => { console.log('status 0'); process.exit(0); });
    req.write(photo.subarray(0, photo.length / 2), () => console.log('half'));
    process.stdin.once('data', () => req.end(photo.subarray(photo.length / 2)));`;
  const child = spawn('docker', ['exec', '-i', storage, 'node', '-e', script, PHOTO], { stdio: ['pipe', 'pipe', 'inherit'] });
  let output = '';
  child.stdout.on('data', (chunk) => (output += chunk));
  if (!(await until(() => output.includes('half')))) throw new Error('the slow upload did not start');
  await sleep(1000);
  return async () => {
    child.stdin.write('go');
    await until(() => output.includes('status'));
    return Number(/status (\d+)/.exec(output)?.[1]);
  };
}
const reserve = (who, of) =>
  JSON.parse(sql(`select public.reserve_tray('${who.id}', '${randomUUID()}', 'exam', current_date, ${of ? `'${of}'` : 'null'})`)).tray_id;

const a = await member('Ana');
const b = await member('Bo');
const c = await member('Cy');
const d = await member('Di');
const e = await member('Ed');
const f = await member('Flo');
// Any member opening the app starts the sweep, so a third member's visits drive it here.
const swept = (test) => until(async () => (await fn('photo-urls', c.token, { tray_ids: [] })) && test());
try {
  // Refused before anything is stored
  check('signed out, saving is refused', (await fn('save-tray', KEY, { photo: PHOTO })).status === 401);
  check('a photo with metadata is refused', (await save(a, { photo: base64(raw) })).data.status === 'invalid_photo');
  check('so is one that is not a JPEG', (await save(a, { photo: base64(Buffer.from('not a photo')) })).data.status === 'invalid_photo');
  check('and one that is cut short', (await save(a, { photo: base64(clean.subarray(0, 5000)) })).data.status === 'invalid_photo');
  const scan = Buffer.from(clean).indexOf(Buffer.from([0xff, 0xda]));
  const hollow = Buffer.concat([clean.subarray(0, scan + 2 + clean[scan + 2] * 256 + clean[scan + 3]), Buffer.from([0xff, 0xd9])]);
  check('one that looks whole but cannot be displayed is refused', (await save(a, { photo: base64(hollow) })).data.status === 'invalid_photo');
  check('a build we never shipped is refused', (await save(a, { app_version: '9.9.9' })).data.status === 'invalid_client');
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
  check('and the interrupted deletion is finished', await swept(() => stored(a.id) === 1));

  // The scheduled job alone. Nothing below calls a function that sweeps until the job has run.
  await save(d);
  const doomed = (await save(a)).data.tray_id;
  await sleep(2000); // Lets sweeps started by the requests above end.
  while ((Date.now() / 1000) % 300 > 285) await sleep(1000); // Keeps clear of the real five-minute job.
  sql(`update public.trays set status = 'deleting' where id = '${doomed}'`);
  sql(`select public.begin_account_deletion('${d.id}')`);
  sql(`update private.account_deletions set requested_at = now() - interval '2 hours' where user_id = '${d.id}'`);
  await sleep(3000);
  check('with nobody using the app, a waiting photo stays put', stored(a.id) === 2 && stored(d.id) === 1);
  sql('select private.request_photo_sweep()');
  check('the scheduled sweep alone removes it', await until(() => stored(a.id) === 1 && files(a.id) === 1));
  check('and the photos of a stalled account deletion', await until(() => stored(d.id) === 0 && files(d.id) === 0));
  sql('select private.cleanup_accounts()');
  check('whose account the scheduled job then removes', sql(`select count(*) from auth.users where id = '${d.id}'`) === '0');
  const claim = await call('/functions/v1/sweep-photos', KEY, { token: randomUUID() });
  check('nobody else can start it', claim.status === 401, claim);

  // Storage hangs, then carries on with the upload it was sent
  const hung_key = randomUUID();
  docker('pause', storage);
  let hung;
  try {
    hung = await save(a, { save_key: hung_key });
  } finally {
    docker('unpause', storage);
    await storageUp();
  }
  check('a save with no answer from Storage fails', hung.status >= 500 && (await total(a)) === 1, hung);
  await sleep(3000);
  check('its photo does not turn up later', stored(a.id) === 1 && files(a.id) === 1, [stored(a.id), files(a.id)]);
  const after = await save(a, { save_key: hung_key });
  check('and the same save works at once', after.data.status === 'saved', after);
  await fn('delete-tray', a.token, { tray_id: after.data.tray_id });

  // An upload that is half-way when its account is deleted, and finishes afterwards
  const control = await slowUpload(`${e.id}/${reserve(e)}.jpg`);
  const landed = await control();
  check('a slow upload to a waiting tray completes', landed === 200 && stored(e.id) === 1, landed);
  const finish = await slowUpload(`${e.id}/${reserve(e)}.jpg`);
  check('the account can be deleted meanwhile', (await fn('delete-account', e.token, {})).data.status === 'deleted');
  const late = await finish();
  check('the late upload is refused', late >= 400, late);
  check('and leaves no photo or file', await until(() => stored(e.id) === 0 && files(e.id) === 0));

  // The privacy check
  const state = (id) => sql(`select status || ' ' || coalesce(purge_reason::text, '-') from public.trays where id = '${id}'`);
  const link = async (id) => (await fn('photo-urls', f.token, { tray_ids: [id] })).data.photos.length;
  const age = (id) => sql(`update public.trays set saved_at = now() - interval '25 hours', check_cutoff_at = now() - interval '1 hour' where id = '${id}'`);
  const checked = async (answer) => {
    gemini.answer = answer;
    gemini.requests.length = 0;
    const id = (await save(f)).data.tray_id;
    await until(() => sql(`select count(*) from public.privacy_checks where tray_id = '${id}' and result is not null`) !== '0');
    return id;
  };
  // Somebody else's photo, due a check while the answers below are being made up.
  const other = (await save(c, { photo: base64(plain) })).data.tray_id;
  const otherIsDue = () => sql(`update public.trays set next_check_at = now() where id = '${other}' and status = 'check_failed'; select private.run_privacy_checks()`);
  await until(() => state(other) === 'check_failed -');
  // A's own retry must not fall due while Gemini is answering: it would pass, and rightly be kept.
  await until(() => sql(`select count(*) from public.trays where owner_id = '${a.id}' and status = 'checking'`) === '0');
  sql(`update public.trays set next_check_at = now() + interval '1 hour' where owner_id = '${a.id}' and status = 'check_failed'`);
  const good = await checked({});
  otherIsDue();
  check('a photo that passes is kept, private to its owner', state(good) === 'private -' && (await link(good)) === 1, state(good));
  check('Gemini was sent that photo once', gemini.requests.length === 1 && gemini.requests[0].text.includes(PHOTO));
  const sent = gemini.requests.map((r) => r.path + r.text.replace(PHOTO, '')).join();
  check('and nothing about the member or the tray', ![f.id, good, 'Flo', '@example.test'].some((part) => sent.includes(part)));
  check('one log event was queued', sql(`select count(*) from public.analytics_delivery where event = 'log' and tray_id = '${good}'`) === '1');

  await until(() => state(other) === 'check_failed -');
  const bad = await checked({ face: true, name: true });
  otherIsDue();
  check('a photo that fails is deleted at once', await until(() => state(bad) === 'blocked unsafe' && stored(f.id) === 1 && files(f.id) === 1), state(bad));
  check('it has no link', (await link(bad)) === 0);
  const why = await call(`/rest/v1/trays?id=eq.${bad}&select=blocked_for`, f.token, undefined, 'GET');
  check('its owner can see why', JSON.stringify(why.data?.[0]?.blocked_for) === '["face","name"]', why.data);
  const { days } = (await call('/rest/v1/rpc/my_log', f.token, { p_month: month })).data;
  check('the calendar shows the photo that is left, and counts both', days[0].latest === good && days[0].count === 2, days);
  check('its log entry stays', (await total(f)) === 2);

  // Retake: a new photo in the same entry
  const entryOf = (id) => sql(`select concat_ws(' ', tray_date, procedure_category, saved_at) from public.trays where id = '${id}'`);
  const was = entryOf(bad);
  check('another member cannot retake it', (await save(c, { retake_of: bad })).data.status === 'not_retakeable');
  check('a photo that passed cannot be retaken', (await save(f, { retake_of: good })).data.status === 'not_retakeable');
  check('a damaged retake changes nothing', (await save(f, { retake_of: bad, photo: base64(hollow) })).data.status === 'invalid_photo' && entryOf(bad) === was && (await total(f)) === 2);
  gemini.answer = {};
  gemini.requests.length = 0;
  const retake_key = randomUUID();
  const retaken = (await save(f, { save_key: retake_key, retake_of: bad, category: 'kids', date: '2026-01-01' })).data.tray_id;
  check('a retake is checked by Gemini and passes', await until(() => state(retaken) === 'private -') && gemini.requests.length === 1, state(retaken));
  check('it keeps the date, category and time of the entry', entryOf(retaken) === was, [entryOf(retaken), was]);
  check('the entry is counted once', (await total(f)) === 2 && sql(`select count(*) from public.trays where id = '${bad}'`) === '0');
  check('and has one log event', sql(`select count(*) from public.analytics_delivery where event = 'log' and actor_id = '${f.id}'`) === '2');
  const lost = await save(f, { save_key: retake_key, retake_of: bad });
  check('repeating the retake finds it saved', lost.data.status === 'saved' && lost.data.tray_id === retaken && (await total(f)) === 2, lost);
  check('retaking the replaced entry again is refused', (await save(f, { retake_of: bad })).data.status === 'not_retakeable');
  await fn('delete-tray', c.token, { tray_id: bad });
  check('another member cannot delete the entry by its old ID', (await total(f)) === 2 && stored(f.id) === 2);
  // As a second phone would, with the entry still open from before the retake.
  const stale = await fn('delete-tray', f.token, { tray_id: bad });
  check('its owner can, and the new photo goes too', stale.data.status === 'deleted' && (await total(f)) === 1 && stored(f.id) === 1 && files(f.id) === 1, stale);
  const twin = await checked({ face: true });
  await until(() => state(twin) === 'blocked unsafe');
  // The winner's photo must pass, or it is rightly deleted before it can be counted.
  gemini.answer = {};
  const pair = await Promise.all([save(f, { retake_of: twin }), save(f, { retake_of: twin })]);
  check('two phones retaking one entry at once: one is saved, the other is told', pair.map((r) => r.data.status).sort().join() === 'not_retakeable,saved', pair);
  check('and the entry has one photo', (await total(f)) === 2 && (await until(() => stored(f.id) === 2)), stored(f.id));
  await fn('delete-tray', f.token, { tray_id: twin });
  // Deleted while a retake is still being uploaded: one photo is stored, one is half-way.
  const ended_entry = await checked({ face: true });
  await until(() => state(ended_entry) === 'blocked unsafe' && stored(f.id) === 1);
  const [first, second] = [0, 1].map(() => `${f.id}/${reserve(f, ended_entry)}`);
  const there = await slowUpload(`${first}.jpg`);
  check('a retake is stored but not saved', (await there()) === 200 && stored(f.id) === 2, stored(f.id));
  const halfway = await slowUpload(`${second}.jpg`);
  const ended = await fn('delete-tray', f.token, { tray_id: ended_entry });
  check('deleting the entry removes that photo before it is confirmed', ended.data.status === 'deleted' && stored(f.id) === 1 && files(first) === 0, [ended, stored(f.id), files(first)]);
  const refused = await halfway();
  check('and the photo still on its way is refused', refused >= 400 && (await until(() => stored(f.id) === 1 && files(f.id) === 1 && files(second) === 0)), refused);
  const second_bad = await checked({ screen: true });
  check('and a photo that fails again can be told apart', await until(() => state(second_bad) === 'blocked unsafe' && stored(f.id) === 1), state(second_bad));

  await until(() => state(other) === 'check_failed -');
  check('made-up answers never touch a photo that is not from this test',
    state(other) === 'check_failed -' && stored(c.id) === 1
      && sql(`select count(*) from public.privacy_checks where tray_id = '${other}' and result = 'error'`) === '3', state(other));

  const unchecked = [];
  for (const answer of ['down', 'garbage']) {
    const id = await checked(answer);
    check(`when Gemini is ${answer}, the photo stays private and unchecked`, state(id) === 'check_failed -' && (await link(id)) === 1, state(id));
    unchecked.push(id);
  }
  gemini.answer = 'hang';
  const hanging = (await save(f)).data.tray_id;
  await sleep(14_000);
  check('so does one that Gemini never answers about', state(hanging) === 'check_failed -', state(hanging));
  unchecked.push(hanging);
  // Deleting a tray while its photo is with Gemini
  gemini.requests.length = 0;
  const checking_tray = (await save(f)).data.tray_id;
  await until(() => gemini.requests.length === 1);
  const asked = Date.now();
  const during = await fn('delete-tray', f.token, { tray_id: checking_tray });
  check('deletion is confirmed only once the photo is no longer being sent', during.data.status === 'deleted' && Date.now() - asked > 5000, [during, Date.now() - asked]);
  check('and that tray and photo are gone', stored(f.id) === 4 && (await total(f)) === 5, stored(f.id));
  gemini.answer = {};
  sql(`update public.trays set next_check_at = now() where id = '${unchecked[0]}'; select private.run_privacy_checks()`);
  check('a retry can pass it', await until(() => state(unchecked[0]) === 'private -'), state(unchecked[0]));
  [good, ...unchecked].forEach(age);
  check('after 24 hours the unchecked photos go and the checked ones stay', await swept(() => stored(f.id) === 2 && files(f.id) === 2), stored(f.id));
  check('with the reason recorded', await swept(() => unchecked.slice(1).every((id) => state(id) === 'check_failed check_expired')));
  check('and every log entry kept', (await total(f)) === 5 && (await link(good)) === 1);
  check('nobody can start a check', (await call('/functions/v1/privacy-check', f.token, { claim: randomUUID() })).status === 401);
  const seen = await call('/rest/v1/rpc/mark_notices_seen', f.token, { p_tray_ids: [second_bad] });
  check('the owner can dismiss a notice', seen.status < 300 && sql(`select owner_notice_seen_at is not null from public.trays where id = '${second_bad}'`) === 't', seen);
  gemini.answer = 'down';

  // Past the cutoff
  sql(`update public.trays set saved_at = now() - interval '25 hours', check_cutoff_at = now() - interval '1 hour' where owner_id = '${a.id}'`);
  const history = () => sql(`select t.status, c.attempt, c.result, c.started_at from public.trays t join public.privacy_checks c on c.tray_id = t.id where t.owner_id = '${a.id}' order by c.attempt`);
  check('after 24 hours without a check there is no link', (await fn('photo-urls', a.token, { tray_ids: [retried.data.tray_id] })).data.photos.length === 0, history());
  check('the photo is deleted', await swept(() => stored(a.id) === 0), history());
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
  await fn('delete-account', f.token, {});
  sql(`delete from auth.users where id in ('${a.id}', '${b.id}', '${c.id}', '${d.id}', '${e.id}', '${f.id}')`);
  fake.closeAllConnections();
  fake.close();
}
console.log(failures ? `${failures} failed` : 'all passed');
process.exit(failures ? 1 : 0);
