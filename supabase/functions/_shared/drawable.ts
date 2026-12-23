import { decode } from 'npm:jpeg-js@0.4.4';

import { isCleanPhoto, PHOTO_SIZE } from './jpeg.ts';

// Decodes a photo in full, to be sure it can be displayed. isCleanPhoto runs first and limits the
// file to 1 MB and exactly 1080 x 1080, so the work and memory here are bounded.

export function isDisplayablePhoto(photo: Uint8Array): boolean {
  if (!isCleanPhoto(photo)) return false;
  try {
    const picture = decode(photo, {
      useTArray: true,
      formatAsRGBA: false,
      tolerantDecoding: false,
      maxResolutionInMP: 2,
      maxMemoryUsageInMB: 64,
    });
    return picture.width === PHOTO_SIZE && picture.height === PHOTO_SIZE;
  } catch {
    return false;
  }
}
