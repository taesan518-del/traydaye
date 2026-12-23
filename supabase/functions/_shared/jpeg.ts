// Reads a JPEG's structure without decoding it. Used by the app to strip a photo before upload
// and by save-tray to refuse anything that wasn't stripped. No imports, so both can use it.

export const PHOTO_SIZE = 1080;
export const MAX_PHOTO_BYTES = 1024 * 1024;

export type Jpeg = {
  width: number;
  height: number;
  /** The same picture with only the parts needed to draw it. */
  bytes: Uint8Array;
};

const SOI = 0xd8;
const EOI = 0xd9;
const SOS = 0xda;
const COM = 0xfe;
const FRAMES = [0xc0, 0xc1, 0xc2];
/** Huffman tables, quantization tables and restart interval. */
const TABLES = [0xc4, 0xdb, 0xdd];

/**
 * Drops every application segment (EXIF, GPS, XMP, IPTC, colour profile, embedded thumbnail),
 * every comment, and anything after the end of the picture. Null if it isn't a complete JPEG.
 */
export function stripJpeg(input: Uint8Array): Jpeg | null {
  if (input[0] !== 0xff || input[1] !== SOI) return null;
  const kept: Uint8Array[] = [input.subarray(0, 2)];
  let size: { width: number; height: number } | null = null;
  let scanned = false;
  let at = 2;

  while (at < input.length) {
    if (input[at] !== 0xff) return null;
    while (input[at + 1] === 0xff) at += 1;
    const marker = input[at + 1];
    if (marker === undefined) return null;
    if (marker === EOI) {
      if (!size || !scanned) return null;
      kept.push(input.subarray(at, at + 2));
      return { ...size, bytes: join(kept) };
    }

    const length = ((input[at + 2] ?? 0) << 8) | (input[at + 3] ?? 0);
    let end = at + 2 + length;
    if (length < 2 || end > input.length) return null;

    if ((marker >= 0xe0 && marker <= 0xef) || marker === COM) {
      at = end;
      continue;
    }
    if (FRAMES.includes(marker)) {
      if (size || length < 8) return null;
      size = {
        height: ((input[at + 5] ?? 0) << 8) | (input[at + 6] ?? 0),
        width: ((input[at + 7] ?? 0) << 8) | (input[at + 8] ?? 0),
      };
    } else if (marker === SOS) {
      if (!size) return null;
      // Picture data runs to the next marker that isn't a stuffed byte or a restart.
      while (end < input.length) {
        const next = input[end + 1] ?? 0;
        if (input[end] === 0xff && next !== 0 && next !== 0xff && !(next >= 0xd0 && next <= 0xd7)) break;
        end += 1;
      }
      scanned = true;
    } else if (!TABLES.includes(marker)) {
      return null;
    }
    kept.push(input.subarray(at, end));
    at = end;
  }
  return null;
}

/** Whether these bytes are a finished tray photo: the right size, and nothing in it to strip. */
export function isCleanPhoto(input: Uint8Array): boolean {
  if (input.length > MAX_PHOTO_BYTES) return false;
  const jpeg = stripJpeg(input);
  return (
    jpeg !== null &&
    jpeg.width === PHOTO_SIZE &&
    jpeg.height === PHOTO_SIZE &&
    jpeg.bytes.length === input.length
  );
}

function join(parts: Uint8Array[]): Uint8Array {
  const out = new Uint8Array(parts.reduce((total, part) => total + part.length, 0));
  let at = 0;
  for (const part of parts) {
    out.set(part, at);
    at += part.length;
  }
  return out;
}
