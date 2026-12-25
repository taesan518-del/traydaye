// Runs the real privacy check on San's own sample photos and lists every mistake.
// The photos stay in their folders and are never committed. Each one is prepared as the app does
// it (upright, middle square, 1080 px, no metadata) and sent to Gemini with the same prompt.
//
//   node scripts/check-samples.mjs [--full] [folder]     default folder: ~/Documents/traydaye-samples
//
// The folder holds safe/ and risky/. The key is read from supabase/functions/.env and never shown.
// macOS only (uses sips). Pass mark: no risky photo missed, and every photo checked. A pass counts
// as the full test that docs/spec.md requires only with at least 150 photos; add --full to require it.
import { Buffer } from 'node:buffer';
import { execFile } from 'node:child_process';
import { mkdtempSync, readdirSync, readFileSync, rmSync } from 'node:fs';
import { homedir, tmpdir } from 'node:os';
import { join } from 'node:path';
import { promisify } from 'node:util';

import { checkPhoto, DEFAULT_MODEL } from '../supabase/functions/_shared/gemini.ts';
import { isCleanPhoto, stripJpeg } from '../supabase/functions/_shared/jpeg.ts';

const run = promisify(execFile);
const full = process.argv.includes('--full');
const root = process.argv.slice(2).find((arg) => !arg.startsWith('--')) ?? join(homedir(), 'Documents/traydaye-samples');
const settings = Object.fromEntries(
  readFileSync(new URL('../supabase/functions/.env', import.meta.url), 'utf8')
    .split('\n').filter((line) => /^[A-Z_]+=/.test(line)).map((line) => line.split(/=(.*)/s).slice(0, 2).map((part) => part.trim())),
);
const key = settings.GEMINI_API_KEY;
const model = settings.GEMINI_MODEL || DEFAULT_MODEL;
if (!key) {
  console.error('No key. Paste it after GEMINI_API_KEY= in supabase/functions/.env');
  process.exit(2);
}

const FULL_TEST = 150;
const PHOTO = /\.(jpe?g|png|heic|heif|webp|tiff?)$/i;
const photosIn = (kind) => {
  const names = readdirSync(join(root, kind)).filter((name) => !name.startsWith('.')).sort();
  names.filter((name) => !PHOTO.test(name)).forEach((name) => console.log(`skipped, not a photo: ${kind}/${name}`));
  return names.filter((name) => PHOTO.test(name)).map((name) => ({ kind, name }));
};

/** The EXIF orientation, 1 to 8. sips keeps the tag but doesn't turn the picture. */
function orientation(jpeg) {
  const exif = jpeg.indexOf('Exif\0\0', 0, 'latin1');
  if (exif < 0 || exif > 65536) return 1;
  const tiff = exif + 6;
  const little = jpeg.toString('latin1', tiff, tiff + 2) === 'II';
  const u16 = (at) => (little ? jpeg.readUInt16LE(at) : jpeg.readUInt16BE(at));
  const ifd = tiff + (little ? jpeg.readUInt32LE(tiff + 4) : jpeg.readUInt32BE(tiff + 4));
  for (let i = 0; i < u16(ifd); i += 1) {
    if (u16(ifd + 2 + i * 12) === 0x0112) return u16(ifd + 10 + i * 12);
  }
  return 1;
}
const TURN = { 3: ['-r', '180'], 6: ['-r', '90'], 8: ['-r', '270'] };

const work = mkdtempSync(join(tmpdir(), 'samples-'));
let next = 0;
async function prepare({ kind, name }) {
  const file = join(work, `${(next += 1)}.jpg`);
  await run('sips', ['-s', 'format', 'jpeg', '-s', 'formatOptions', '100', join(root, kind, name), '--out', file]);
  const turn = TURN[orientation(readFileSync(file))];
  if (turn) await run('sips', [...turn, file]);
  const { stdout } = await run('sips', ['-g', 'pixelWidth', '-g', 'pixelHeight', file]);
  const side = String(Math.min(...stdout.match(/\d+$/gm).map(Number)));
  await run('sips', ['-c', side, side, file]);
  await run('sips', ['-z', '1080', '1080', '-s', 'formatOptions', '80', file]);
  const photo = stripJpeg(new Uint8Array(readFileSync(file)))?.bytes;
  rmSync(file);
  if (!photo || !isCleanPhoto(photo)) throw new Error('could not prepare this photo');
  return Buffer.from(photo).toString('base64');
}

const BUSY = new Set(['429', '500', '503', 'no_answer']);
async function check(sample) {
  const started = Date.now();
  let verdict;
  try {
    const photo = await prepare(sample);
    for (let attempt = 1; attempt <= 3; attempt += 1) {
      verdict = await checkPhoto(photo, { key, model });
      if (verdict.result !== 'error' || !BUSY.has(verdict.code)) break;
      await new Promise((resolve) => setTimeout(resolve, attempt * 3000));
    }
  } catch {
    verdict = { result: 'error', reasons: [], code: 'not_prepared' };
  }
  return { ...sample, ...verdict, ms: Date.now() - started };
}

try {
  const queue = [...photosIn('risky'), ...photosIn('safe')];
  const results = [];
  await Promise.all(Array.from({ length: 4 }, async () => {
    while (queue.length > 0) results.push(await check(queue.shift()));
  }));
  results.sort((a, b) => `${a.kind}/${a.name}`.localeCompare(`${b.kind}/${b.name}`, undefined, { numeric: true }));

  const of = (kind, result) => results.filter((r) => r.kind === kind && r.result === result);
  const list = (title, found, detail = () => '') => {
    console.log(`\n${title}: ${found.length}`);
    found.forEach((r) => console.log(`  ${r.kind}/${r.name}${detail(r)}`));
  };
  const risky = results.filter((r) => r.kind === 'risky').length;
  const missed = of('risky', 'safe');
  const unchecked = results.filter((r) => r.result === 'error');
  console.log(`Model: ${model}\nRisky photos: ${risky}, safe photos: ${results.length - risky}`);
  const answers = { safe: 'safe', unsafe: 'risky', error: 'not checked' };
  const rows = results.map((r) => [r.name, r.kind, answers[r.result], r.reasons.join(', ') || (r.code ?? '-'),
    r.result === 'error' ? 'NOT CHECKED' : answers[r.result] === r.kind ? 'ok' : r.kind === 'risky' ? 'MISSED' : 'BLOCKED']);
  console.log(`\n| File | Expected | Gemini | Reason | |\n|---|---|---|---|---|\n${rows.map((row) => `| ${row.join(' | ')} |`).join('\n')}`);
  list('RISKY PHOTOS MISSED', missed);
  list('Safe photos blocked', of('safe', 'unsafe'), (r) => ` (${r.reasons.join(', ')})`);
  list('Not checked', unchecked, (r) => ` (${r.code})`);
  list('Risky photos caught', of('risky', 'unsafe'), (r) => ` (${r.reasons.join(', ')})`);
  const passed = risky > 0 && risky < results.length && missed.length === 0 && unchecked.length === 0
    && (!full || results.length >= FULL_TEST);
  console.log(`\n${passed ? 'PASS' : 'NOT PASSED'}: the pass mark is no risky photo missed, with every photo checked.`);
  if (results.length < FULL_TEST) {
    console.log(`This was a small test: ${results.length} photos. The full test of ${FULL_TEST} to 200 is still required before any real member joins.`);
  }
  process.exitCode = passed ? 0 : 1;
} finally {
  rmSync(work, { recursive: true, force: true });
}
