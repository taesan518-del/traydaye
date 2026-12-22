/// <reference types="node" />
import { readFileSync } from 'fs';
import { join } from 'path';

import { isCleanPhoto, stripJpeg } from '../../../../supabase/functions/_shared/jpeg';

// A made-up picture with a camera name, GPS position and comment added.
const original = new Uint8Array(readFileSync(join(__dirname, '../../../../e2e/media/tray.jpg')));
const text = (bytes: Uint8Array) => Buffer.from(bytes).toString('latin1');
const segment = (marker: number, body: number[]) => [0xff, marker, 0, body.length + 2, ...body];

// The smallest structure stripJpeg accepts, for a chosen size.
function tiny(width: number, height: number, extra: number[] = []): Uint8Array {
  return Uint8Array.from([
    0xff, 0xd8, ...extra,
    ...segment(0xdb, [0, 1]),
    ...segment(0xc0, [8, height >> 8, height & 255, width >> 8, width & 255, 1, 1, 0x11, 0]),
    ...segment(0xc4, [0, 1]),
    ...segment(0xda, [1, 1, 0, 0, 63, 0]), 1, 0xff, 0, 2, 0xff, 0xd0, 3,
    0xff, 0xd9,
  ]);
}

it('removes location, camera and comments and keeps the picture', () => {
  expect(text(original)).toMatch(/Exif[\s\S]*MADEUPCAMERA/);
  const stripped = stripJpeg(original);
  expect(stripped).toMatchObject({ width: 1600, height: 1200 });
  expect(text(stripped!.bytes)).not.toMatch(/Exif|MADEUPCAMERA|made-up|JFIF|ICC_PROFILE/);
  // Stripping again finds nothing more, and the picture data is untouched.
  expect(stripJpeg(stripped!.bytes)!.bytes).toEqual(stripped!.bytes);
  expect(text(stripped!.bytes).slice(-2000)).toBe(text(original).slice(-2000));
});

it('drops anything after the end of the picture, such as a second image', () => {
  const clean = tiny(1080, 1080);
  const padded = Uint8Array.from([...clean, ...tiny(10, 10)]);
  expect(isCleanPhoto(padded)).toBe(false);
  expect(stripJpeg(padded)!.bytes).toEqual(clean);
});

it.each([0xe0, 0xe1, 0xe2, 0xed, 0xef, 0xfe])('refuses a photo with a %i segment', (marker) => {
  const marked = tiny(1080, 1080, segment(marker, [1, 2, 3]));
  expect(isCleanPhoto(marked)).toBe(false);
  expect(isCleanPhoto(stripJpeg(marked)!.bytes)).toBe(true);
});

it('refuses the wrong size and anything that is not a whole JPEG', () => {
  expect(isCleanPhoto(tiny(1080, 1080))).toBe(true);
  expect(isCleanPhoto(tiny(1080, 1079))).toBe(false);
  expect(stripJpeg(tiny(1080, 1080).subarray(0, -2))).toBeNull();
  expect(stripJpeg(Uint8Array.from([0x89, 0x50, 0x4e, 0x47]))).toBeNull();
  expect(stripJpeg(new Uint8Array())).toBeNull();
});
