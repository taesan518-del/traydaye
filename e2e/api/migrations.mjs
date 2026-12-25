// Applies this branch's migrations to a database that already has members and trays, and checks
// that nothing of theirs is lost (AGENTS.md rule 13). Uses a scratch database inside the LOCAL
// Postgres container and removes it afterwards; the local app data isn't touched.
// Run from the repo root: node e2e/api/migrations.mjs
import { execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import { readdirSync, readFileSync } from 'node:fs';

const FIRST_NEW = '20261224000100';
const DB = `migration_test_${randomUUID().replaceAll('-', '')}`;
const inDb = (args, input) =>
  execFileSync('docker', ['exec', '-i', 'supabase_db_traydaye', ...args], { input, encoding: 'utf8', stdio: ['pipe', 'pipe', 'pipe'], maxBuffer: 1e8 });
const admin = (query) => inDb(['psql', '-U', 'postgres', '-qAtc', query]);
const run = (script, strict = true) => inDb(['psql', '-U', 'postgres', '-d', DB, '-qAt', '-v', `ON_ERROR_STOP=${strict ? 1 : 0}`, '-1'].filter((arg) => strict || arg !== '-1'), script).trim();

let failures = 0;
function check(name, actual, expected) {
  const ok = JSON.stringify(actual) === JSON.stringify(expected);
  console.log(`${ok ? 'ok  ' : 'FAIL'} - ${name}${ok ? '' : `: ${JSON.stringify(actual)} instead of ${JSON.stringify(expected)}`}`);
  if (!ok) failures += 1;
}

const files = readdirSync('supabase/migrations').filter((file) => file.endsWith('.sql')).sort();
// pg_cron works in one database only, so here a stand-in just remembers what was scheduled.
const migrate = (file) => run(readFileSync(`supabase/migrations/${file}`, 'utf8').replace(/create extension if not exists pg_cron;/g, ''));

admin(`create database ${DB}`);
try {
  run(`create schema extensions; create extension pgcrypto schema extensions; create extension "uuid-ossp" schema extensions;
    create schema cron; create table cron.job (jobname text primary key, schedule text, command text);
    create function cron.schedule(text, text, text) returns void language sql as
      'insert into cron.job values ($1, $2, $3) on conflict (jobname) do update set schedule = $2, command = $3';
    create function cron.unschedule(text) returns boolean language sql as 'delete from cron.job where jobname = $1 returning true';`);
  // Supabase's own Auth and Storage tables, without our trigger on them, which a migration adds.
  run(inDb(['pg_dump', '-U', 'postgres', '--schema-only', '-n', 'auth', '-n', 'storage', 'postgres']), false);
  run('drop trigger if exists guard_tray_photo on storage.objects');

  files.filter((file) => file < FIRST_NEW).forEach(migrate);
  const A = '00000000-0000-0000-0000-0000000000a1';
  const B = '00000000-0000-0000-0000-0000000000b2';
  const tray = (n) => `10000000-0000-0000-0000-00000000000${n}`;
  run(`insert into auth.users (id, email, email_confirmed_at, aud, role) values
      ('${A}', 'a@example.test', now(), 'authenticated', 'authenticated'), ('${B}', 'b@example.test', now(), 'authenticated', 'authenticated');
    insert into public.profiles (id, display_name, friend_code) values ('${A}', 'Alex', 'AAAA2222'), ('${B}', 'Bea', 'BBBB3333');
    insert into public.cohort_invites (code, display_name, expires_at, used_by, used_at) values ('ABCDE23456', 'Alex', now(), '${A}', now()), ('BCDEF23456', 'Bea', now(), '${B}', now()), ('CDEFG23456', 'Cy', now(), null, null);
    insert into public.analytics_delivery (actor_id, event, app_version, platform) values ('${A}', 'sign_up', '1.0.0', 'ios'), ('${B}', 'sign_up', '1.0.0', 'ios');
    insert into public.trays (id, owner_id, save_key, procedure_category, tray_date) select ('10000000-0000-0000-0000-00000000000' || n)::uuid, case when n < 5 then '${A}'::uuid else '${B}' end, gen_random_uuid(), 'endo', ('2026-12-0' || n)::date from generate_series(1, 6) n;
    insert into storage.objects (bucket_id, name) select 'tray-photos', owner_id || '/' || id || '.jpg' from public.trays where id <> '${tray(3)}';
    -- 1 fresh, 2 past its day but not yet purged, 3 already purged, 4 uploading, 5 another member's, 6 theirs too, and fails its check during the upgrade
    update public.trays set status = 'checking', saved_at = now() - interval '2 hours', check_cutoff_at = now() + interval '22 hours' where id in ('${tray(1)}', '${tray(5)}', '${tray(6)}');
    update public.trays set status = 'checking', saved_at = now() - interval '25 hours', check_cutoff_at = now() - interval '1 hour' where id = '${tray(2)}';
    update public.trays set status = 'check_failed', saved_at = now() - interval '3 days', check_cutoff_at = now() - interval '2 days', photo_purged_at = now(), purge_reason = 'check_expired' where id = '${tray(3)}';`);
  const snapshot = () => run(`select md5(string_agg(r, '|' order by r)) from (
      select concat_ws(',', id, owner_id, save_key, procedure_category, tray_date, created_at, saved_at, check_cutoff_at, photo_purged_at) r from public.trays
      union all select concat_ws(',', id, coalesce(to_jsonb(p) ->> 'first_name', to_jsonb(p) ->> 'display_name'), outfit) from public.profiles p
      union all select concat_ws(',', event_id, actor_id, event, occurred_at) from public.analytics_delivery
      union all select concat_ws(',', id, name) from storage.objects) x`);
  const before = snapshot();
  const join = (who, username) => run(`select public.join_traydaye('${who}', 'Alex', 'Lee', '${username}', '1.0.0', 'ios') ->> 'status'`);
  const members = () => run(`select md5(string_agg(concat_ws(',', id, first_name, last_name, username, outfit), '|' order by id)) from public.profiles`);
  let finished;

  const added = files.filter((file) => file >= FIRST_NEW);
  added.forEach((file) => {
    if (file.startsWith('20261224000400')) {
      // As an earlier version of this slice could leave an attempt: open, on a tray it gave up on.
      run(`insert into public.privacy_checks (tray_id, attempt) values ('${tray(3)}', 1)`);
    }
    if (file.startsWith('20261224000600')) {
      // A photo that failed its check before the reasons were kept on the tray.
      run(`insert into public.privacy_checks (tray_id, attempt, claimed_at, result, reasons) values ('${tray(6)}', 1, now(), 'unsafe', '{screen}');
        update public.trays set status = 'blocked', next_check_at = null where id = '${tray(6)}'`);
    }
    if (file.startsWith('20261225001000')) {
      // One has finished joining before the friends slice arrives.
      check('one adds a last name and username', join(A, 'alexlee'), 'joined');
      finished = members();
    }
    if (file.startsWith('20261225001100')) {
      // A member whose username is reserved from now on keeps it.
      run(`update public.profiles set username = 'admin' where id = '${A}'`);
      migrate(file);
      check('reserving usernames takes none away', run(`select username from public.profiles where id = '${A}'`), 'admin');
      check('and San can put it right in the dashboard', run(`select private.claim_username('admin', 'alexlee')`), '@admin is now @alexlee.');
      check('members are otherwise as they were', members(), finished);
      return;
    }
    migrate(file);
    if (file.startsWith('20261225001000')) {
      check('the friends migration keeps names, usernames and outfits', members(), finished);
      check('and makes nobody friends', run('select count(*) from public.friendships'), '0');
    }
  });
  check('an attempt left open on a finished tray is closed', run(`select result from public.privacy_checks where tray_id = '${tray(3)}'`), 'timeout');
  check(`${added.length} new migrations keep every member, tray, photo and event as it was`, snapshot(), before);
  check('statuses after the upgrade', run('select string_agg(status::text, \' \' order by id) from public.trays'), 'check_failed checking check_failed uploading check_failed blocked');
  check('a photo that failed its check has its reason, and its history', run(`select t.blocked_for, c.attempt, c.result, c.reasons from public.trays t join public.privacy_checks c on c.tray_id = t.id where t.id = '${tray(6)}'`), '{screen}|1|unsafe|{screen}');
  check('photos inside their 24 hours are due a check, and no others', run('select string_agg(right(id::text, 1), \' \' order by id) from public.trays where next_check_at is not null'), '1 5');
  check('those photos can still be seen by their owner', run(`select count(*) from public.viewable_photos('${A}', array['${tray(1)}', '${tray(2)}', '${tray(3)}', '${tray(4)}']::uuid[])`), '1');
  check('only the photo past its day and the unsafe one are purged', run('select p from public.photos_to_purge(100) p order by p'), `${A}/${tray(2)}.jpg\n${B}/${tray(6)}.jpg`);
  check('an earlier deletion still gets its one notice', run('select count(*) from public.trays where photo_purged_at is not null and owner_notice_seen_at is null'), '1');
  check('totals count the same trays', run(`set role authenticated; set request.jwt.claims to '{"sub":"${A}","role":"authenticated"}'; select public.my_log('2026-12-01') ->> 'total'`), '3');
  check('both jobs are scheduled', run('select count(*) from cron.job where jobname in (\'run-privacy-checks\', \'sweep-photos\')'), '2');
  check('the first run starts both checks', run('select private.run_privacy_checks()'), '2');
  run(`select public.claim_check(claim), public.finish_check(claim, 'safe', '{}', 'test', 1) from public.privacy_checks where tray_id = '${tray(1)}'`);
  check('and an old photo can pass and be kept', run(`select status from public.trays where id = '${tray(1)}'`), 'private');
  // Members who joined with an invite, after open sign-up
  check('both are still members, one with only the names to finish', run('select string_agg(concat_ws(\' \', first_name, last_name, username), \',\' order by first_name) from public.profiles'), 'Alex Lee alexlee,Bea');
  check('whose username the other cannot take', join(B, 'AlexLee'), 'username_taken');
  check('and has no second sign_up', run(`select count(*) from public.analytics_delivery where actor_id = '${A}' and event = 'sign_up'`), '1');
  check('nothing about invites is left', run(`select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace where n.nspname in ('public', 'private') and c.relname ~ 'invite|pending_signups'`), '0');
  check('nor any function that still mentions them', run(`select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname in ('public', 'private') and p.prosrc ~ 'cohort_invites|invite_failures|issued_invite|pending_signups|display_name'`), '0');
  // Friends, for members from before the upgrade
  const as = (who, call) => run(`set role authenticated; set request.jwt.claims to '{"sub":"${who}","role":"authenticated"}'; select ${call}`);
  check('someone still without a username cannot be found or asked', [as(A, `public.search_members('bea') ->> 'people'`), as(A, `public.send_friend_request('${B}')`)], ['[]', 'not_found']);
  check('the other finishes too', join(B, 'bea_l'), 'joined');
  check('then the two can find each other', as(B, `public.search_members('alex') #>> '{people,0,username}'`), 'alexlee');
  check('and become friends', [as(B, `public.send_friend_request('${A}')`), as(A, `public.answer_friend_request('${B}', true)`)], ['sent', 'friends']);
  run(`select private.set_welcome_friend('alexlee')`);
  check('members from before the upgrade can still be offered San', run(`select count(*) from public.profiles where welcome_answered_at is null`), '2');
  // Entries from before the upgrade can be retaken: one that failed its check, and one never checked.
  for (const [owner, entry, key] of [[B, tray(6), 7], [A, tray(3), 8]]) {
    const was = run(`select concat_ws(' ', tray_date, procedure_category, saved_at) from public.trays where id = '${entry}'`);
    const retake = JSON.parse(run(`select public.reserve_tray('${owner}', '${tray(key)}', 'kids', '2026-12-20', '${entry}')`)).tray_id;
    run(`insert into storage.objects (bucket_id, name) values ('tray-photos', '${owner}/${retake}.jpg')`);
    check('an old entry can be retaken', run(`select public.finish_tray('${owner}', '${retake}', '1.0.0', 'ios')`), 't');
    check('and keeps its day, category and time', run(`select concat_ws(' ', tray_date, procedure_category, saved_at) from public.trays where id = '${retake}'`), was);
  }
  check('totals still count the same trays', run(`set role authenticated; set request.jwt.claims to '{"sub":"${A}","role":"authenticated"}'; select public.my_log('2026-12-01') ->> 'total'`), '3');
  check('the upload under way can still finish', run(`select public.finish_tray('${A}', '${tray(4)}', '1.0.0', 'ios')`), 't');
  check('deleting an account still takes its trays', run(`delete from auth.users where id = '${B}'; select count(*) from public.trays where owner_id = '${B}'`), '0');
  check('and its friendships', run('select count(*) from public.friendships'), '0');
} finally {
  // Only ever the one created above.
  admin(`drop database ${DB} with (force)`);
}
console.log(failures ? `${failures} failed` : 'all passed');
process.exit(failures ? 1 : 0);
