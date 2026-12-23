/// <reference types="node" />
import { encode } from 'jpeg-js';

import { isDisplayablePhoto } from '../../../../supabase/functions/_shared/drawable';
import { isCleanPhoto, stripJpeg } from '../../../../supabase/functions/_shared/jpeg';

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
const join = (...parts: Uint8Array[]) => new Uint8Array(Buffer.concat(parts));

it('accepts a photo that can be displayed', () => {
  expect(isDisplayablePhoto(good)).toBe(true);
});

it.each<[string, Uint8Array]>([
  ['no picture data at all', join(good.subarray(0, scan), end)],
  ['half of its picture data', join(good.subarray(0, scan + Math.floor((good.length - scan) / 2)), end)],
  ['no tables to decode with', join(good.subarray(0, 2), good.subarray(Buffer.from(good).indexOf(Buffer.from([0xff, 0xc0]))))],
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
