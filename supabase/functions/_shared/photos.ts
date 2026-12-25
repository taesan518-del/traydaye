import { admin, logFailure, url } from './http.ts';

// Tray photos in Storage. Never log a path or a URL (docs/privacy-rules.md).

const BUCKET = 'tray-photos';

export const photos = admin.storage.from(BUCKET);

declare const EdgeRuntime: { waitUntil(work: Promise<unknown>): void };

/** Removes photos. One that is already gone counts as success. */
export async function removePhotos(paths: string[]): Promise<boolean> {
  if (paths.length === 0) return true;
  const { error } = await photos.remove(paths);
  if (error) logFailure('remove_photos', error);
  return !error;
}

/** Finishes trays whose photo is gone. */
export async function settle(): Promise<void> {
  const { error } = await admin.rpc('settle_trays');
  if (error) logFailure('settle_trays', error);
}

/**
 * Runs the database step that begins a deletion. It is refused while a photo of the tray or account
 * may be on its way to Gemini, so this asks again for a little longer than that can last.
 */
export async function beginDeletion<T>(step: () => PromiseLike<{ data: T; error: { code?: string } | null }>): Promise<T> {
  const until = Date.now() + 24_000;
  for (;;) {
    const { data, error } = await step();
    if (!error) return data;
    if (error.code !== '55006' || Date.now() > until) throw error;
    await new Promise((resolve) => setTimeout(resolve, 500));
  }
}

const UPLOAD_TIMEOUT_MS = 30_000;

/**
 * Stores a new photo, never replacing one. Gives up after 30 seconds. An upload that carries on
 * after that is refused by the database once its tray is abandoned (guard_tray_photo).
 */
export async function storePhoto(path: string, photo: Uint8Array): Promise<boolean> {
  const key = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
  try {
    const response = await fetch(`${url}/storage/v1/object/${BUCKET}/${path}`, {
      method: 'POST',
      headers: {
        apikey: key,
        Authorization: `Bearer ${key}`,
        'Content-Type': 'image/jpeg',
        'Cache-Control': 'max-age=0',
        'x-upsert': 'false',
      },
      body: photo,
      signal: AbortSignal.timeout(UPLOAD_TIMEOUT_MS),
    });
    await response.body?.cancel();
    if (!response.ok) logFailure('upload', { code: String(response.status) });
    return response.ok;
  } catch {
    logFailure('upload', { code: 'no_answer' });
    return false;
  }
}

/** Removes everything that should be gone, 100 at a time. Stops at the first failure. */
export async function sweep(): Promise<void> {
  for (let batch = 0; batch < 20; batch += 1) {
    const { data, error } = await admin.rpc('photos_to_purge', { p_limit: 100 });
    if (error) {
      logFailure('photos_to_purge', error);
      return;
    }
    const paths = (data ?? []) as string[];
    const removed = await removePhotos(paths);
    await settle();
    if (!removed || paths.length < 100) return;
  }
}

/**
 * After answering, removes any photo, from any account, that should no longer exist: a failed
 * deletion, a dead upload, or one past its 24 hours. The caller learns nothing about it.
 */
export function sweepLater(): void {
  EdgeRuntime.waitUntil(sweep().catch((error) => logFailure('sweep', error)));
}
