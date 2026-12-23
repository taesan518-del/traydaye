import { Directory, File, Paths } from 'expo-file-system';
import { ImageManipulator, SaveFormat } from 'expo-image-manipulator';

import { MAX_PHOTO_BYTES, PHOTO_SIZE, stripJpeg } from '../../../supabase/functions/_shared/jpeg';

// Turns a new photo into what may leave the phone (rule 5): a 1080 x 1080 JPEG of at most 1 MB
// with no location or other metadata. The result lives in memory only.

const QUALITIES = [0.8, 0.6, 0.4, 0.2];

function toBytes(base64: string): Uint8Array {
  const text = atob(base64);
  const bytes = new Uint8Array(text.length);
  for (let i = 0; i < text.length; i += 1) bytes[i] = text.charCodeAt(i);
  return bytes;
}

function toBase64(bytes: Uint8Array): string {
  const parts: string[] = [];
  for (let i = 0; i < bytes.length; i += 8192) parts.push(String.fromCharCode(...bytes.subarray(i, i + 8192)));
  return btoa(parts.join(''));
}

function remove(entry: File | Directory): void {
  try {
    if (entry.exists) entry.delete();
  } catch {
    // Already gone, or in use; the next clean-up tries again.
  }
}

/** Removes every temporary copy, including any left by an app that was closed part-way. Runs when the app
 * starts, on sign-out and account deletion, and around every use of the camera. */
export function clearTemporaryPhotos(uri?: string): void {
  if (uri) remove(new File(uri));
  remove(new Directory(Paths.cache, 'Camera'));
  // Left by the photo picker in builds from before slice 02b.
  remove(new Directory(Paths.cache, 'ImagePicker'));
  remove(new Directory(Paths.cache, 'ImageManipulator'));
  try {
    // Anything written straight into the cache folder.
    for (const entry of new Directory(Paths.cache).list()) {
      if (entry instanceof File && /\.(jpe?g|png|heic|heif|gif|webp|dng|tiff?)$/i.test(entry.uri)) remove(entry);
    }
  } catch {
    // No cache folder yet.
  }
}

/** Base64 JPEG, cropped to the middle square. Throws if the photo can't be used. */
export async function preparePhoto(uri: string): Promise<string> {
  try {
    // Rendered first so that the size below is the upright one.
    const upright = await ImageManipulator.manipulate(uri).renderAsync();
    const side = Math.min(upright.width, upright.height);
    const square = await ImageManipulator.manipulate(upright)
      .crop({
        originX: Math.floor((upright.width - side) / 2),
        originY: Math.floor((upright.height - side) / 2),
        width: side,
        height: side,
      })
      .resize({ width: PHOTO_SIZE, height: PHOTO_SIZE })
      .renderAsync();

    for (const compress of QUALITIES) {
      const { base64 } = await square.saveAsync({ base64: true, compress, format: SaveFormat.JPEG });
      const jpeg = base64 ? stripJpeg(toBytes(base64)) : null;
      if (!jpeg || jpeg.width !== PHOTO_SIZE || jpeg.height !== PHOTO_SIZE) throw new Error('unexpected photo');
      if (jpeg.bytes.length <= MAX_PHOTO_BYTES) return toBase64(jpeg.bytes);
    }
    throw new Error('photo too large');
  } finally {
    clearTemporaryPhotos(uri);
  }
}
