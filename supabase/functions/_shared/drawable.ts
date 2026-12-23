import { decode } from 'npm:jpeg-js@0.4.4';

import { isCleanPhoto, PHOTO_SIZE } from './jpeg.ts';
import { readsToEnd } from './jpegScan.ts';

/**
 * Whether a photo is ready to keep and can be displayed. isCleanPhoto runs first and limits the file
 * to 1 MB and exactly 1080 x 1080, so the work here is bounded. Phones make ordinary (baseline)
 * JPEGs, which readsToEnd checks quickly. Any other kind is decoded in full.
 */
export function isDisplayablePhoto(photo: Uint8Array): boolean {
  if (!isCleanPhoto(photo)) return false;
  return readsToEnd(photo) ?? decodes(photo);
}

function decodes(photo: Uint8Array): boolean {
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
