import { admin, logFailure } from './http.ts';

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

async function sweep(): Promise<void> {
  const { data, error } = await admin.rpc('photos_to_purge', { p_limit: 100 });
  if (error) {
    logFailure('photos_to_purge', error);
    return;
  }
  await removePhotos((data ?? []) as string[]);
  await settle();
}

/**
 * After answering, removes any photo, from any account, that should no longer exist: a failed
 * deletion, a dead upload, or one past its 24 hours. The caller learns nothing about it.
 */
export function sweepLater(): void {
  EdgeRuntime.waitUntil(sweep().catch((error) => logFailure('sweep', error)));
}
