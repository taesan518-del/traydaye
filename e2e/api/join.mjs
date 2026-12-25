// Joining, signing in and deleting an account through the real functions and Auth, on the LOCAL
// stack only. Run from the repo root after `supabase start`: node e2e/api/join.mjs
// It makes accounts at @join.example.test and removes them at the end.
import { execFileSync } from 'node:child_process';
import { Buffer } from 'node:buffer';
import { createHmac, randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';

const env = Object.fromEntries(
  readFileSync('.env.local', 'utf8').split('\n').map((line) => /^([A-Z_]+)=(.*)$/.exec(line)).filter(Boolean).map((m) => [m[1], m[2].trim()]),
);
const URL_ = env.EXPO_PUBLIC_SUPABASE_URL;
const KEY = env.EXPO_PUBLIC_SUPABASE_ANON_KEY;
if (!/^http:\/\/(127\.0\.0\.1|localhost):/.test(URL_)) {
  console.error('Refusing to run: EXPO_PUBLIC_SUPABASE_URL is not local');
  process.exit(1);
}

let failures = 0;
function check(name, ok, got) {
  console.log(`${ok ? 'ok  ' : 'FAIL'} - ${name}${ok || got === undefined ? '' : `: ${JSON.stringify(got)}`}`);
  if (!ok) failures += 1;
}
const sql = (query) => execFileSync('docker', ['exec', 'supabase_db_traydaye', 'psql', '-U', 'postgres', '-Atc', query], { encoding: 'utf8' }).trim();
const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

async function call(path, token, body, method = 'POST') {
  const response = await fetch(URL_ + path, {
    method,
    headers: { apikey: KEY, Authorization: `Bearer ${token}`, 'Content-Type': 'application/json' },
    body: body === undefined ? undefined : JSON.stringify(body),
  });
  const text = await response.text();
  try {
    return { status: response.status, data: JSON.parse(text) };
  } catch {
    return { status: response.status, data: text };
  }
}
const start = (email) => call('/functions/v1/join', KEY, { action: 'start', email });
const complete = (token, more = {}) =>
  call('/functions/v1/join', token, { action: 'complete', first_name: 'Mina', last_name: 'Lee', username: 'mina', app_version: '1.0.0', platform: 'ios', ...more });
const signInCode = (email) => call('/auth/v1/otp', KEY, { email, create_user: false });
const verify = (email, token) => call('/auth/v1/verify', KEY, { email, token, type: 'email' });
const profile = (token) => call('/rest/v1/profiles?select=first_name,last_name,username', token, undefined, 'GET');
const remove = (token) => call('/functions/v1/delete-account', token, {});

const run = randomUUID().slice(0, 8);
const address = (name) => `${name}-${run}@join.example.test`;
const handle = (name) => `${name}_${run}`;
const inbox = async (email) => (await (await fetch(`http://127.0.0.1:54324/api/v1/search?query=to:${email}`)).json()).messages ?? [];
/** The code in the `nth` email to this address, waiting for it to arrive. */
async function otp(email, nth = 1) {
  for (let i = 0; i < 40; i += 1) {
    const messages = await inbox(email);
    if (messages.length >= nth) {
      const { Text } = await (await fetch(`http://127.0.0.1:54324/api/v1/message/${messages[0].ID}`)).json();
      return /\b\d{6}\b/.exec(Text)?.[0];
    }
    await sleep(250);
  }
  throw new Error(`no code number ${nth} for ${email}`);
}
const users = (email) => sql(`select count(*) from auth.users where email = '${email}'`);

async function joining() {
  const email = address('new');
  const first = await start(email.toUpperCase());
  check('a new address is sent a code, with no invite', first.data.email === 'sent', first);
  const code = await otp(email);
  check('and stays unconfirmed until it is entered', sql(`select count(*) from auth.users where email = '${email}' and email_confirmed_at is null`) === '1');
  const again = await start(email);
  check('asking again within a minute sends nothing', again.data.email === 'recently_sent' && (await inbox(email)).length === 1, again);
  const direct = await call('/auth/v1/otp', KEY, { email: address('nobody'), create_user: true });
  check('Auth never signs up an address by itself', direct.status >= 400 && users(address('nobody')) === '0', direct);
  const early = await signInCode(email);
  check('nor sends its own code to one nobody has confirmed', early.status >= 400 && (await inbox(email)).length === 1, early);
  const wrong = await verify(email, code === '000000' ? '000001' : '000000');
  check('a wrong code is refused', wrong.status >= 400 && !wrong.data.access_token, wrong);
  const session = (await verify(email, code)).data;
  check('the right one signs in', Boolean(session.access_token));

  // Half-finished: signed in, not joined. Signing in again on another phone carries on from there.
  check('no profile yet', JSON.stringify((await profile(session.access_token)).data) === '[]');
  const halfway = await start(email);
  check('a confirmed address gets the normal sign-in code', halfway.data.email === 'client', halfway);
  await sleep(1100);
  const sent = await signInCode(email);
  check('which Auth sends', sent.status === 200, sent);
  const token = (await verify(email, await otp(email, 2))).data.access_token;
  check('and which signs in', Boolean(token));

  check('joining needs a session', (await complete(KEY)).status === 401);
  const noLast = await complete(token, { last_name: '', username: handle('mina') });
  check('a missing last name is refused', noLast.data.status === 'invalid_name', noLast);
  const odd = await complete(token, { username: 42 });
  check('so is a username that is not text', odd.data.status === 'invalid_username', odd);
  const old = await complete(token, { username: handle('mina'), app_version: '0.0.1' });
  check('and an unknown build', old.data.status === 'invalid_client', old);
  const reserved = await complete(token, { username: 'S_a_n' });
  check('a name that could pass for San is refused like a taken one', JSON.stringify(reserved.data) === '{"status":"username_taken"}', reserved);
  const joined = await complete(token, { username: handle('MINA') });
  check('then the names are accepted', joined.data.status === 'joined', joined);
  const mine = await profile(token);
  check('and are in the profile', JSON.stringify(mine.data) === JSON.stringify([{ first_name: 'Mina', last_name: 'Lee', username: handle('mina') }]), mine);
  check('joining twice changes nothing', (await complete(token, { username: handle('other') })).data.status === 'already_member');
  check('one sign_up is queued', sql(`select count(*) from public.analytics_delivery a join auth.users u on u.id = a.actor_id where u.email = '${email}' and a.event = 'sign_up'`) === '1');
  check('signed out, nobody can read profiles', (await profile(KEY)).status >= 400);
  const rpc = await call('/rest/v1/rpc/join_traydaye', token, { p_user_id: randomUUID(), p_first_name: 'A', p_last_name: 'B', p_username: 'abc', p_app_version: '1.0.0', p_platform: 'ios' });
  check('members cannot call the database function', rpc.status >= 400, rpc);
  return { email, token };
}

/** Joins a member called Bo with the given username, or says what was refused. */
async function another(name, username) {
  const email = address(name);
  await start(email);
  const { access_token: token } = (await verify(email, await otp(email))).data;
  return { email, token, result: await complete(token, { first_name: 'Bo', username }) };
}

async function overlapping() {
  const email = address('same');
  const answers = await Promise.all([1, 2, 3, 4].map(() => start(email)));
  await sleep(1500);
  check('four overlapping starts send one email', answers.filter((a) => a.data.email === 'sent').length === 1 && (await inbox(email)).length === 1, answers.map((a) => a.data));
  check('and make one account', users(email) === '1');
  for (const bad of ['', 'mina', 'a b@example.test', `${'a'.repeat(250)}@example.test`, null]) {
    check(`${JSON.stringify(bad)?.slice(0, 20)} is not an address`, (await start(bad)).status === 400);
  }
}

/** An address confirmed between our check and Auth's: a temporary local trigger plays the race. */
async function confirmedMeanwhile() {
  const email = address('race');
  sql(`insert into auth.users (instance_id, id, email, aud, role, confirmation_token, recovery_token, email_change_token_new, email_change, created_at, updated_at)
    values ('00000000-0000-0000-0000-000000000000', gen_random_uuid(), '${email}', 'authenticated', 'authenticated', '', '', '', '', now(), now());
    create function private.join_test_verify() returns trigger language plpgsql security definer set search_path = '' as $f$ begin
      update auth.users set email_confirmed_at = now() where email = '${email}' and private.email_hash(email) = new.email_hash; return new; end $f$;
    create trigger join_test_verify after insert on private.code_sends for each row execute function private.join_test_verify();`);
  const answer = await start(email);
  sql('drop trigger join_test_verify on private.code_sends; drop function private.join_test_verify()');
  check('an address confirmed during the send uses the normal sign-in code', answer.data.email === 'client', answer);
  check('and its hash is not kept', sql(`select count(*) from private.code_sends where email_hash = private.email_hash('${email}')`) === '0');
}

/** The limits, through the real function. The counts belong to this Mac's own network, so they are put back. */
async function limits() {
  const startFrom = async (email, headers) =>
    (await (await fetch(`${URL_}/functions/v1/join`, {
      method: 'POST',
      headers: { apikey: KEY, Authorization: `Bearer ${KEY}`, 'Content-Type': 'application/json', ...headers },
      body: JSON.stringify({ action: 'start', email }),
    })).json()).email;
  sql("delete from private.code_limits where kind = 'network'");
  const email = address('often');
  check('a code is sent', (await startFrom(email)) === 'sent');
  const row = sql("select subject || ' ' || used from private.code_limits where kind = 'network'");
  check('and counted once for the network, as a keyed hash', /^[0-9a-f]{64} 1$/.test(row), row);
  sql(`update private.code_sends set reserved_at = reserved_at - interval '61 seconds' where email_hash = private.email_hash('${email}');
    update private.code_limits set used = 6 where kind = 'address' and subject = encode(private.email_hash('${email}'), 'hex')`);
  check('an address that was sent six in an hour gets no more', (await startFrom(email)) === 'address_limit' && (await inbox(email)).length === 1);
  check('but its last code still works', Boolean((await verify(email, await otp(email))).data.access_token));
  check('and then it signs in like any member', (await startFrom(email)) === 'client');
  sql("update private.code_limits set used = 150 where kind = 'network'");
  check('a network over its limit gets no code for a new address', (await startFrom(address('late'))) === 'network_limit' && users(address('late')) === '0');
  sql(`insert into auth.users (instance_id, id, email, email_confirmed_at, aud, role, confirmation_token, recovery_token, email_change_token_new, email_change, created_at, updated_at)
    values ('00000000-0000-0000-0000-000000000000', gen_random_uuid(), '${address('member')}', now(), 'authenticated', 'authenticated', '', '', '', '', now(), now())`);
  check('nor learns whether an address has an account', (await startFrom(address('member'))) === 'network_limit');
  check('but a member it was already answered about can try again', (await startFrom(email)) === 'client');
  check('and cannot get round it by forging where it is', (await startFrom(address('late'), { 'X-Forwarded-For': '203.0.113.9', 'X-Real-IP': '203.0.113.9' })) === 'network_limit');
  sql("delete from private.code_limits where kind = 'network'");
}

function forged() {
  const part = (data) => Buffer.from(JSON.stringify(data)).toString('base64url');
  const body = `${part({ alg: 'HS256', typ: 'JWT' })}.${part({ sub: randomUUID(), role: 'authenticated', aud: 'authenticated', exp: Math.floor(Date.now() / 1000) + 3600 })}`;
  return `${body}.${createHmac('sha256', 'not-the-project-secret-not-the-project-secret').update(body).digest('base64url')}`;
}

try {
  await confirmedMeanwhile();
  await limits();
  const [mina, bo] = await Promise.all([joining(), another('bo', handle('bo')), overlapping()]);
  check('a second member joins', bo.result.data.status === 'joined', bo.result);
  const cy = await another('cy', handle('Mina').toUpperCase());
  check('a taken username is refused, whatever its case', cy.result.data.status === 'username_taken', cy.result);
  check('and says nothing about who has it', JSON.stringify(Object.keys(cy.result.data)) === '["status"]', cy.result);
  check('the same person can pick another', (await complete(cy.token, { username: handle('cy') })).data.status === 'joined');

  // Two people asking for one username at the same moment, through the real function
  const [di, ed] = await Promise.all([another('di', ''), another('ed', '')]);
  const race = await Promise.all([di, ed].map(({ token }) => complete(token, { username: handle('both') })));
  check('two people asking for one username: one gets it', race.map((r) => r.data.status).sort().join() === 'joined,username_taken', race);

  // Signing out and back in
  await call('/auth/v1/logout?scope=local', bo.token, {});
  check('signing out ends the session', (await call('/auth/v1/user', bo.token, undefined, 'GET')).status >= 400);
  check('coming back needs only the address', (await start(bo.email)).data.email === 'client');
  await signInCode(bo.email);
  const back = (await verify(bo.email, await otp(bo.email, 2))).data.access_token;
  check('and finds the same member', (await profile(back)).data[0]?.username === handle('bo'));

  // Deleting
  check('deleting needs a session', (await remove(KEY)).status === 401);
  check('and a forged token is refused', (await remove(forged())).status === 401);
  const deleted = await remove(mina.token);
  check('deleting the account is confirmed', deleted.data.status === 'deleted' && users(mina.email) === '0', deleted);
  check('the old token reads nothing', JSON.stringify((await profile(mina.token)).data) === '[]');
  check('and a retry with it is confirmed too', (await remove(mina.token)).data.status === 'deleted');
  const rejoin = await start(mina.email);
  check('the same address can join again straight away', rejoin.data.email === 'sent', rejoin);
  const fresh = (await verify(mina.email, await otp(mina.email, 3))).data.access_token;
  check('as somebody new', JSON.stringify((await profile(fresh)).data) === '[]');
  check('and may have the old username, which is free again', (await complete(fresh, { username: handle('mina') })).data.status === 'joined');

  // A deletion whose last step failed
  sql(`select public.begin_account_deletion(id) from auth.users where email = '${cy.email}'`);
  check('an account being deleted cannot be signed in to with its old session', (await call('/auth/v1/user', cy.token, undefined, 'GET')).status >= 400);
  check('and the app can finish it', (await remove(cy.token)).data.status === 'deleted' && users(cy.email) === '0');
} finally {
  sql(`delete from private.code_limits where split_part(subject, ':', 1) in (select encode(private.email_hash(email), 'hex') from auth.users where email like '%-${run}@join.example.test')`);
  sql(`delete from private.code_sends where email_hash in (select private.email_hash(email) from auth.users where email like '%-${run}@join.example.test')`);
  sql(`delete from auth.users where email like '%-${run}@join.example.test'`);
}
console.log(failures ? `${failures} failed` : 'all passed');
process.exit(failures ? 1 : 0);
