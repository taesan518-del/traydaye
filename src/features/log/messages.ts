// User-facing copy for the log, shared so tests and screens agree.

import type { BlockReason } from './api';

export const LOG_INTRO = 'A private log for dental professionals. Only you can see these trays.';
export const SETUPS_ONLY = 'Set-ups only, before the patient comes in';
export const LOAD_FAILED = "We couldn't load your log. Check your connection and try again.";
export const PHOTO_FAILED = "We couldn't use that photo. Take it again.";
export const CAMERA_REFUSED_TITLE = 'TrayDaye can’t use your camera';
export const CAMERA_REFUSED =
  'To log a tray, turn on Camera for TrayDaye in Settings, then come back. It’s only used when you photograph a tray.';
export const CAMERA_FAILED = "The camera didn't start. Close TrayDaye and open it again.";
export const CHOOSE_CATEGORY = 'Pick a category.';
export const SAVE_REFUSED = "That tray wasn't saved. Take the photo again and retry.";
export const SAVE_DELETED = 'This tray was already saved, and has since been deleted.';
export const RETAKE_KEEPS = 'Your new photo goes in the same log entry.';
export const RETAKE_GONE = 'This entry was deleted, or already has a new photo.';
export const SAVE_BUSY = 'Still saving. Try again in a moment.';
export const SAVE_UNCONFIRMED =
  "We couldn't confirm that your tray was saved. Tap Save again. It won't be added twice.";
export const PHOTO_CLEARED = "This photo wasn't saved in time, so it was cleared. Take it again.";
export const SAVE_CLEARED =
  "We couldn't confirm your save, and this photo has now been cleared. Look in your log first. If the tray isn't there, take it again.";
export const DELETE_TRAY_UNCONFIRMED = "We couldn't confirm that your tray was deleted. Try again.";
export const PHOTO_EXPIRING = "This photo couldn't be checked, so it's being deleted. Your log entry is kept.";
export const PHOTO_EXPIRED = "This photo couldn't be checked, so it was deleted. Your log entry is kept.";
export const CHECKING_PHOTO = 'Checking photo';

const SPOTTED: Record<BlockReason, string> = {
  face: 'a face',
  screen: 'a screen',
  name: 'a name',
  xray: 'an X-ray',
  patient_document: 'patient paperwork',
};

/** Why a photo failed its check: "We spotted a face and a screen, so this photo was deleted. …" */
export function blockedMessage(reasons: BlockReason[], deleted = true): string {
  const found = reasons.map((reason) => SPOTTED[reason]).filter(Boolean);
  const list = found.length > 1 ? `${found.slice(0, -1).join(', ')} and ${found[found.length - 1]}` : found[0];
  const why = list ? `We spotted ${list}` : "This photo didn't pass the privacy check";
  return `${why}, so ${list ? 'this photo' : 'it'} ${deleted ? 'was' : 'is being'} deleted. Your log entry is kept.`;
}
export const PHOTO_UNAVAILABLE = 'Photo unavailable';
