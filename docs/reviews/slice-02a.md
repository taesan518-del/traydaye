# Slice 02a review request: private log

Branch `taesan518-del/slice/02a-private-log`. Built overnight on 23 Dec 2026 without San.

## Questions for San
Each has a working choice in place that is easy to undo.

1. **Photos disappear after 24 hours for now. Is that all right until the privacy check exists?** The privacy rules say a photo without a passed check gets no link and is deleted 24 hours after saving, "whether or not a worker ran". The check isn't built, so this applies to every photo. The log entry, its date and all totals stay, and the entry says "This photo couldn't be checked, so it was deleted. Your log entry is kept." I kept the rule because you asked me to leave out anything that conflicts with it. To keep test photos longer, change one interval in `finish_tray`, in a new migration.
2. **Is it all right that deleting an account can, rarely, take up to ten minutes to confirm?** This happens only if file storage stopped answering while a photo was being uploaded, because that photo could still arrive. The account is locked straight away. The app says deletion isn't confirmed and offers Try again. If you never retry, the server finishes it within about an hour and a quarter.
3. **The `log` analytics event isn't queued yet.** docs/analytics-events.md expects it from `save-tray`. You didn't list it for this slice, and nothing is sent anywhere yet. It must be added before 18 January, because week-4 retention is counted from it.
4. **Weeks run Monday to Sunday.** Deleting the only tray in a week takes that week off "total weeks logged".
5. **"Recent categories first" means the last three you used,** then the rest in your order.
6. **Category totals follow the year of the month on screen,** by the tray's date. Categories with no trays that year aren't listed.
7. **You can't change a tray's category or date after saving.** Delete it and log it again. data-model.md allows a category change later.
8. **I changed the docs to match:** your ten categories replace the six in data-model.md, and the photo now goes through our server function rather than straight to storage, so nothing unchecked is ever stored.

9. **Pilot builds need one check** (Codex, can wait): a build is only free of the photo picker if `EXPO_PUBLIC_TEST_PHOTO_LIBRARY` isn't set when it is made. 02b should remove the picker.
10. **The server checks a photo's structure, not that it can be drawn** (Codex, can wait). A damaged file sent by something other than our app could be saved as a tray with a blank photo, seen only by its sender. A full check needs an image decoder on the server.

## What changed
- **First fixes** (`Forget the email hash…`): a send that Auth reports as failed now clears both places the hashed email was kept, including when the address turned out to be verified already. The Maestro typo flow erases until nothing of the typo is left. The invite-switching bug is untouched, as San asked. docs/spec.md has the sharing limits.
- **Database** (`20261223000200_trays.sql`, and `20261223000300_review_photo_cleanup.sql` after the first review): `trays`, the private `tray-photos` bucket, `my_log` for the totals, and service-only operations for saving, deleting and purging.
- **Edge Functions:** `save-tray`, `delete-tray`, `photo-urls` and the scheduled `sweep-photos`. `delete-account` now removes photos first.
- **App:** the Log tab (totals, month calendar, categories), Log a tray, a day's trays, and one tray with Delete. Styles are in `src/theme`.
- **Photo library picker:** development builds, and builds made with `EXPO_PUBLIC_TEST_PHOTO_LIBRARY=on`. It is compiled out of any other build.

## Rules touched
1 (keys), 2 (RLS), 3 (private bucket, 60-second links), 4 (owner only; 24-hour cutoff), 5 (resize and strip in the app, checked again on the server), 6 (San's exception for 02a), 7 (no text fields), 8 (new migrations only), 9 (libraries below).

## New libraries (rule 9)
| Library | Reason |
|---|---|
| expo-image-picker | The stand-in photo picker San approved. Only used in development and test builds |
| expo-image-manipulator | Crops and resizes to 1080 px and re-encodes as JPEG |
| expo-file-system | Deletes the temporary copies that the two libraries above leave on the phone |
| expo-image | Shows photos from memory only. React Native's own image view can cache them to disk |

## How to test by tapping
1. Log tab: Total trays 0, Total weeks logged 0.
2. Log a tray > Choose a photo > pick one > pick a category > Save.
3. Today's square shows the photo. Both totals are 1, and the category is listed.
4. Tap today, then the tray. Delete tray > Delete. Both totals are 0 again.
5. Log two trays on one day: a small 2 appears. Change the date of another to last month and look for it there.

## Unsure
- Stripping every metadata block also removes the colour profile, so colours may look slightly flatter on some photos.
- The photo is drawn again from a renewed link about every 45 seconds. The picture itself stays in memory, so it isn't downloaded again.

## Codex review 1 · 23 Dec 2026 · full reply, word for word

<!-- codex-1 start -->
I found **4 must-fix issues**, all involving deletion or photo retention. I found no direct path for another member to read an owner's private trays or obtain their photo links.

## Must fix

### 1. Account deletion can finish before an upload arrives

**High confidence · Code review**

- `supabase/functions/save-tray/index.ts:44–59, 96–103`
- `supabase/functions/delete-account/index.ts:52–68, 102–119`
- `supabase/migrations/20261223000200_trays.sql:256–257, 373–376`

The 30-second upload timeout stops waiting for Storage without cancelling the upload. The failed save can then abandon its reservation, remove a photo that hasn't arrived yet and clear the database row.

Account deletion subsequently sees no outstanding upload or photo and reports success. The original upload can still complete afterwards, leaving a private photo belonging to a deleted account.

**Change:** Keep a durable record of outstanding uploads until their completion or cancellation is confirmed. Account deletion must wait for those writes to finish and verify Storage again before reporting success. Add a test that deliberately delays Storage completion beyond the timeout.

### 2. Failed deletions and expired photos can remain indefinitely

**High confidence · Code review**

- `supabase/functions/_shared/photos.ts:25–40`
- `supabase/migrations/20261223000200_trays.sql:330–358, 446–449`

The cleanup sweep runs only when somebody uses one of the relevant Edge Functions. If Storage fails during deletion and nobody subsequently uses the app, the photo remains indefinitely. The scheduled account cleanup explicitly refuses to remove accounts that still have photos.

The same problem affects every unchecked photo reaching its 24-hour cutoff. A sweep also processes only 100 objects per invocation.

The review request acknowledges this limitation. It still breaks the deletion requirements in `docs/privacy-rules.md`.

**Change:** Schedule an independent, retryable cleanup worker that drains outstanding batches, confirms removal and completes frozen account deletions. Test recovery without making another app request.

### 3. A delayed save retry can recreate a deleted tray

**High confidence · Code review**

- `supabase/migrations/20261223000200_trays.sql:180–198, 296–301`
- `src/features/log/api.ts:66–72`

The save key prevents duplicates only while the tray row exists.

A save succeeds but its response is lost. The owner deletes the tray from another device. Once cleanup removes the row, a delayed retry carrying the original save key and photo creates a fresh tray and uploads the deleted photo again.

**Change:** Retain a separate record of completed and deleted save keys, without retaining the photo or category. Reject retries of deleted saves. Keep abandoned, never-completed reservations retryable. Add a save → delete → replay test.

### 4. Interrupted photo preparation can leave original photos on the phone

**Medium-high confidence · Code review**

- `src/features/log/preparePhoto.ts:24–37, 62–64`
- `app/(tabs)/log/new.tsx:43–45, 58–68`
- `src/features/auth/AuthProvider.tsx:65–72`

Normal preparation clears temporary files. If the app is killed during preparation, that cleanup never runs. If the picker fails after writing a temporary file but before returning its URI, preparation never starts.

The next cleanup is triggered by opening the new-tray screen. Signing out or deleting the account clears the image memory cache but doesn't clear these temporary files. They can include the original photo and its location metadata.

**Change:** Clear the picker and manipulator temporary directories on startup, picker failure, sign-out and account deletion. Coordinate cleanup with any active preparation. Test an interrupted preparation followed by account deletion without reopening the new-tray screen.

## Can wait

### 5. The server accepts an invalid JPEG as a real photo

**High confidence · Reproduced**

- `supabase/functions/_shared/jpeg.ts:52–66, 77–85`
- `supabase/functions/save-tray/index.ts:72–73`

I ran `isCleanPhoto` against an 18-byte invalid JPEG containing the expected dimensions and an empty scan. It returned `true`.

The parser checks markers and dimensions but doesn't establish that the image can actually be decoded. A malformed upload can therefore produce a saved log entry with an unusable photo.

**Change:** Validate the image with a bounded JPEG decoder before accepting it. Add malformed-frame, empty-scan and truncated-image tests.

The supplied photo fixture did pass my separate metadata-stripping check. Its EXIF, camera-name, comment and colour-profile markers were removed.

### 6. The pilot picker restriction depends entirely on a build flag

**High confidence · Code review**

- `src/features/log/photoLibrary.ts:9–17`
- `src/features/log/__tests__/photoLibrary.test.ts:25–38`

Any release build with `EXPO_PUBLIC_TEST_PHOTO_LIBRARY=on` enables the picker. The code has no independent way to distinguish an approved test build from a pilot build carrying that flag.

The existing test establishes that the picker is disabled when the flag is absent. It doesn't establish that a pilot build cannot enable it.

**Change:** Restrict the flag to an explicit test build profile and fail pilot builds if it is enabled. Verify a real pilot bundle before distribution.

I accept the approved development and test exception for 02a.

### 7. Photos from later batches can remain displayed past expiry

**High confidence · Code review**

- `src/features/log/api.ts:90–104`
- `src/features/log/usePhotoLinks.ts:35–49`

A day containing more than 50 trays requires multiple requests, each with a different expiry time. The hook schedules one expiry timer for the earliest batch. When it fires, it removes expired links but doesn't schedule another expiry timer for the remaining links.

If renewal hangs, later photos can stay displayed beyond their permitted 60 seconds.

**Change:** After filtering expired links, schedule the next remaining expiry independently of renewal. Test staggered expiries with a hanging renewal request.

### 8. The app can claim a photo was deleted before removal is confirmed

**High confidence · Code review**

- `src/features/log/TrayPhoto.tsx:24–34`
- `src/features/log/messages.ts:13`

Reaching the cutoff displays the deletion message even when `photo_purged_at` is null and Storage removal is still pending or failing.

**Change:** Hide the photo immediately at expiry, show a pending-removal message, and claim deletion only after the server confirms it.

### 9. The required `log` analytics event is missing

**High confidence · Code review**

- `supabase/migrations/20261223000200_trays.sql:237–240`
- `docs/reviews/slice-02a.md:9`

A completed save doesn't queue the event required by `docs/analytics-events.md`. This would leave the pilot's logging and retention measurements incomplete.

**Change:** Queue the event transactionally with the first successful save, using a separate `log_id` and stable delivery ID. Ensure retries cannot produce duplicate events.

## Access controls and test integrity

- **Owner-only access:** The tray RLS policy, private bucket, service-only functions and authenticated owner checks look correct on inspection. I found no cross-account read or deletion path.
- **Blocked users:** The access tests use a stranger to represent all other members because blocking doesn't exist yet. Add explicit blocked-user coverage when that feature lands.
- **Overlapping saves:** The unique owner/save-key constraint and reservation locking handle ordinary concurrent retries correctly. The account freeze also serializes correctly against database-level save completion. Finding 1 concerns the separate Storage operation.
- **Existing tests:** I found no weakened or removed assertion. The mistyped-email Maestro change retains the final address assertion and adds an erasure check. The API smoke changes add coverage.
- **Approved scope:** I accepted the ten categories, private-only logging, temporary picker and unchanged invite-switching bug.

## Verification performed

| Check | Result |
|---|---|
| Branch comparison against `main...HEAD` | Reviewed |
| TypeScript no-emit check | Passed |
| `git diff --check main...HEAD` | Passed |
| JPEG fixture metadata removal | Passed for inspected markers |
| Invalid JPEG acceptance | Reproduced |
| Lint, Jest, pgTAP, Maestro and live Storage integration | Not run |

I kept the review read-only and made no workspace changes. The database and Storage race findings are based on code inspection, without live reproduction.

Verdict: must fix 4
<!-- codex-1 end -->

### Replies to review 1 (Claude Code)
All four must-fix findings were right, and all are fixed.

1. **Late uploads · fixed.** My own test had seen an upload arrive 13 seconds after its timeout, but I had only covered the deleted-tray case. The upload is now cancelled at 30 seconds. An upload with no clear answer keeps a hidden record for ten minutes, and account deletion isn't confirmed while one exists. Tests: `19_photo_cleanup`, and `e2e/api/trays.mjs` with Storage frozen mid-upload. The ten minutes is a limit I chose, not a confirmation from Storage, which can't give one. The scheduled sweep would still remove anything later than that.
2. **Cleanup with nobody using the app · fixed.** A database job runs every five minutes and calls the new `sweep-photos`, which works through every waiting batch. The functions register their own address, and the job makes a one-time token for each call, so there is no secret to set up. A stalled account is then removed by the existing job. Tests: `19_photo_cleanup`, and `trays.mjs`, which finishes an interrupted deletion using only the job's function.
3. **Replay after deletion · fixed.** `private.deleted_saves` keeps the random key of each deleted save and nothing about the tray. Tests: save, delete, replay in both `19_photo_cleanup` and `trays.mjs`. An unfinished save can still be retried. I also found that a failed upload whose clean-up failed made its own retry look deleted; its key is now freed at once.
4. **Leftover originals on the phone · fixed.** Temporary photos are now cleared when the app starts, when the session ends (sign-out or account deletion) and when the picker fails. Preparation in progress clears its own files when it stops. Tests: `signOutClearsPhotos`, `preparePhoto` and `NewTrayScreen`.
7. **Photos past expiry in later batches · fixed.** Each photo now goes at its own time, whatever renewal is doing (`usePhotoLinks` test).
8. **"Deleted" said too early · fixed.** It says "being deleted" until the server confirms.

**5, 6 and 9 wait for San:** Questions 10, 9 and 3.
