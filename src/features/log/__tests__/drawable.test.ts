/// <reference types="node" />
import { readFileSync } from 'fs';
import { join } from 'path';

import { decode, encode } from 'jpeg-js';

import { isDisplayablePhoto } from '../../../../supabase/functions/_shared/drawable';
import { isCleanPhoto, stripJpeg } from '../../../../supabase/functions/_shared/jpeg';
import { readsToEnd } from '../../../../supabase/functions/_shared/jpegScan';

function picture(size: number): Uint8Array {
  const data = Buffer.alloc(size * size * 4);
  for (let i = 0; i < data.length; i += 1) data[i] = (i * 7 + (i >> 9)) & 255;
  return stripJpeg(new Uint8Array(encode({ data, width: size, height: size }, 60).data))!.bytes;
}
const good = picture(1080);
/** Where the picture data starts: after the scan header. */
const scan = (() => {
  const at = Buffer.from(good).indexOf(Buffer.from([0xff, 0xda]));
  return at + 2 + good[at + 2]! * 256 + good[at + 3]!;
})();
const end = Uint8Array.from([0xff, 0xd9]);
const glue = (...parts: Uint8Array[]) => new Uint8Array(Buffer.concat(parts));

it('accepts a photo that can be displayed', () => {
  expect(isDisplayablePhoto(good)).toBe(true);
});

it.each<[string, Uint8Array]>([
  ['no picture data at all', glue(good.subarray(0, scan), end)],
  ['half of its picture data', glue(good.subarray(0, scan + Math.floor((good.length - scan) / 2)), end)],
  ['no tables to decode with', glue(good.subarray(0, 2), good.subarray(Buffer.from(good).indexOf(Buffer.from([0xff, 0xc0]))))],
])('refuses a photo with %s, which looks whole from outside', (_name, broken) => {
  expect(isDisplayablePhoto(broken)).toBe(false);
});

it('refuses the 18-byte kind of picture that Codex found, with only its size right', () => {
  const hollow = Uint8Array.from([0xff, 0xd8, 0xff, 0xc0, 0, 8, 8, 4, 0x38, 4, 0x38, 0, 0xff, 0xda, 0, 2, 0xff, 0xd9]);
  expect(isCleanPhoto(hollow)).toBe(true);
  expect(isDisplayablePhoto(hollow)).toBe(false);
});

it('still refuses the wrong size', () => {
  expect(isDisplayablePhoto(picture(64))).toBe(false);
});

it('never accepts a damaged photo that a full decoder refuses', () => {
  // A smaller picture and a fixed sequence, so that this is quick and always the same.
  const small = picture(96);
  let seed = 7;
  const random = (below: number) => (seed = (seed * 48271) % 2147483647) % below;
  let refused = 0;
  for (let run = 0; run < 1500; run += 1) {
    const damaged = Uint8Array.from(small);
    for (let i = 0; i <= run % 4; i += 1) damaged[2 + random(small.length - 4)] = random(256);
    const stripped = stripJpeg(damaged)?.bytes;
    if (!stripped || readsToEnd(stripped) !== true) {
      refused += 1;
      continue;
    }
    expect(() => decode(stripped, { useTArray: true, tolerantDecoding: false })).not.toThrow();
  }
  expect(refused).toBeGreaterThan(100);
  expect(refused).toBeLessThan(1500);
});

it('reads a real camera-style photo, and leaves other kinds to the full decoder', () => {
  const tray = stripJpeg(new Uint8Array(readFileSync(join(__dirname, '../../../../e2e/media/tray.jpg'))))!.bytes;
  expect(readsToEnd(tray)).toBe(true);
  const progressive = Uint8Array.from(tray);
  progressive[Buffer.from(tray).indexOf(Buffer.from([0xff, 0xc0])) + 1] = 0xc2;
  expect(readsToEnd(progressive)).toBeNull();
});

it('refuses tables of a kind that does not exist', () => {
  const table = Buffer.from(good).indexOf(Buffer.from([0xff, 0xdb])) + 4;
  // Codex's example: precision 2, with the values and the length to match.
  const wide = glue(good.subarray(0, table), Uint8Array.from([0x20]), good.subarray(table + 1, table + 65), new Uint8Array(64).fill(1), good.subarray(table + 65));
  const length = good[table - 2]! * 256 + good[table - 1]! + 64;
  wide.set([length >> 8, length & 255], table - 2);
  const numbered = Uint8Array.from(good);
  numbered[table] = 0x05;
  for (const photo of [wide, numbered]) {
    expect(readsToEnd(photo)).toBe(false);
    expect(isDisplayablePhoto(photo)).toBe(false);
  }
});

it('refuses damage around the picture data, by itself or with the full decoder', () => {
  const at = scan - (good[scan - 11] === 0xda ? 12 : 14);
  expect([good[at], good[at + 1]]).toEqual([0xff, 0xda]);
  const body = good.subarray(0, good.length - 2);
  const longer = glue(good.subarray(0, scan), Uint8Array.from([0]), good.subarray(scan));
  longer[at + 3] = good[at + 3]! + 1;
  const odd = [
    glue(body, Uint8Array.from([0xff, 0xda, 0, 8, 1, 9, 0, 0, 63, 0]), end),
    glue(body, Uint8Array.from([0xff, 0xdb, 0, 5, 0x20, 1, 2]), end),
    longer,
  ];
  for (const photo of odd) {
    expect(readsToEnd(photo)).not.toBe(true);
    expect(isDisplayablePhoto(photo)).toBe(false);
  }
});
