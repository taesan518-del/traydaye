# Slice 02a review request: private log

Branch `taesan518-del/slice/02a-private-log`. Built overnight on 23 Dec 2026 without San.

## Questions for San
Each has a working choice in place that is easy to undo. San answered all of them on 23 Dec 2026.

1. **Photos disappear after 24 hours for now. Is that all right until the privacy check exists?** The privacy rules say a photo without a passed check gets no link and is deleted 24 hours after saving, "whether or not a worker ran". The check isn't built, so this applies to every photo. The log entry, its date and all totals stay, and the entry says "This photo couldn't be checked, so it was deleted. Your log entry is kept." I kept the rule because you asked me to leave out anything that conflicts with it. To keep test photos longer, change one interval in `finish_tray`, in a new migration.
   > **San, 23 Dec 2026:** yes, photos expire after 24 hours until the privacy check exists. In 02b, photos that pass the check are kept.
2. **When a hosted project is set up, can you have this checked first?** Late photos are refused by a trigger on Storage's own table (`storage.objects`). It works on the local stack. I haven't touched a hosted service, so I can't confirm it is allowed there. If it isn't, the migration stops with an error; nothing would be skipped silently. Run `e2e/api/trays.mjs`'s late-upload case against a staging project before launch (the script only runs locally today).
   > **San, 23 Dec 2026:** agreed. Test it on the hosted project before any real member joins.
3. **The `log` analytics event isn't queued yet.** docs/analytics-events.md expects it from `save-tray`. You didn't list it for this slice, and nothing is sent anywhere yet. It must be added before 18 January, because week-4 retention is counted from it.
   > **San, 23 Dec 2026:** add the `log` event in 02b, following docs/analytics-events.md.
4. **Weeks run Monday to Sunday.** Deleting the only tray in a week takes that week off "total weeks logged".
   > **San, 23 Dec 2026:** yes, Monday-to-Sunday weeks, and deleting a week's only tray removes that week.
5. **"Recent categories first" means the last three you used,** then the rest in your order.
   > **San, 23 Dec 2026:** agreed, keep it.
6. **Category totals follow the year of the month on screen,** by the tray's date. Categories with no trays that year aren't listed.
   > **San, 23 Dec 2026:** agreed, keep it.
7. **You can't change a tray's category or date after saving.** Delete it and log it again. data-model.md allows a category change later.
   > **San, 23 Dec 2026:** members can edit both the category and the date of a saved tray, in a small slice before launch. The date can't be in the future, and totals and the calendar update to match.
8. **I changed the docs to match:** your ten categories replace the six in data-model.md, and the photo now goes through our server function rather than straight to storage, so nothing unchecked is ever stored.
   > **San, 23 Dec 2026:** agreed.

9. **Pilot builds need one check** (Codex, can wait): a build is only free of the photo picker if `EXPO_PUBLIC_TEST_PHOTO_LIBRARY` isn't set when it is made. 02b should remove the picker.
   > **San, 23 Dec 2026:** yes, 02b removes the photo picker completely.
10. **The server checks a photo's structure, not that it can be drawn** (Codex, can wait). A damaged file sent by something other than our app could be saved as a tray with a blank photo, seen only by its sender. A full check needs an image decoder on the server.
   > **San, 23 Dec 2026:** agreed. 02b adds a check that the photo can be displayed.
11. **Nobody is told once that a photo was deleted** (Codex, can wait). privacy-rules.md asks for a one-time notice. For now only the tray itself says so. It needs an extra field, and matters most once the privacy check exists. Shall it go in the privacy check slice?
   > **San, 23 Dec 2026:** agreed. 02b adds the one-time notice.

## What changed
- **First fixes** (`Forget the email hash…`): a send that Auth reports as failed now clears both places the hashed email was kept, including when the address turned out to be verified already. The Maestro typo flow erases until nothing of the typo is left. The invite-switching bug is untouched, as San asked. docs/spec.md has the sharing limits.
- **Database** (`20261223000200_trays.sql`, then `20261223000300_review_photo_cleanup.sql` and `20261223000400_refuse_late_photos.sql` after the reviews): `trays`, the private `tray-photos` bucket, `my_log` for the totals, and service-only operations for saving, deleting and purging.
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

1. **Late uploads · fixed, then replaced after review 2.** My own test had seen an upload arrive 13 seconds after its timeout, but I had only covered the deleted-tray case. The first fix waited ten minutes for a photo that might still arrive. Review 2 rightly called that an assumption; see its reply 1.
2. **Cleanup with nobody using the app · fixed.** A database job runs every five minutes and calls the new `sweep-photos`, which works through every waiting batch. The functions register their own address, and the job makes a one-time token for each call, so there is no secret to set up. A stalled account is then removed by the existing job. Tests: `19_photo_cleanup`, and `trays.mjs`, which finishes an interrupted deletion using only the job's function.
3. **Replay after deletion · fixed.** `private.deleted_saves` keeps the random key of each deleted save and nothing about the tray. Tests: save, delete, replay in both `19_photo_cleanup` and `trays.mjs`. An unfinished save can still be retried. I also found that a failed upload whose clean-up failed made its own retry look deleted; its key is now freed at once.
4. **Leftover originals on the phone · fixed.** Temporary photos are now cleared when the app starts, when the session ends (sign-out or account deletion) and when the picker fails. Preparation in progress clears its own files when it stops. Tests: `signOutClearsPhotos`, `preparePhoto` and `NewTrayScreen`.
7. **Photos past expiry in later batches · fixed.** Each photo now goes at its own time, whatever renewal is doing (`usePhotoLinks` test).
8. **"Deleted" said too early · fixed.** It says "being deleted" until the server confirms.

**5, 6 and 9 wait for San:** Questions 10, 9 and 3.

## Codex review 2 · 23 Dec 2026 · full reply, word for word

<!-- codex-2 start -->
I found **one remaining must-fix issue**. The first review’s account-deletion race is substantially reduced, but deletion can still be confirmed before a late upload arrives.

I found no direct path for another member to read a private tray or obtain its photo link, and no weakened existing test.

## Must fix

### 1. Account deletion still relies on an unproven upload timeout

**High confidence in the code path. Medium confidence in occurrence. Code review only.**

- `supabase/migrations/20261223000300_review_photo_cleanup.sql:13–30, 184–190, 209–212`
- `supabase/functions/_shared/photos.ts:31–53`
- `supabase/functions/delete-account/index.ts:52–68, 102–119`
- `e2e/api/trays.mjs:174–188`

The new implementation remembers an uncertain upload for ten minutes. After that, it assumes the upload cannot arrive.

Aborting the caller's HTTP request after 30 seconds does not establish that Storage stopped processing it. If Storage completes after the ten-minute window, account deletion can already have returned success.

The scheduled sweep should eventually remove the orphan. That materially improves the original implementation, but still violates the deletion requirement in `docs/privacy-rules.md:135–140` to finish outstanding work and never report completion early.

The new API test advances the reservation's age by eleven minutes and checks that deletion would stop waiting. It does not establish that Storage cannot subsequently complete the write.

**Change:** Establish a guaranteed upper bound on outstanding Storage writes, or introduce a mechanism that prevents late writes from committing after deletion. Preserve the outstanding record until that guarantee applies. Cover both interactive deletion and scheduled account cleanup. Add an integration test in which Storage completes after the chosen window.

## Can wait

### 2. A crashed save can still be mistaken for a deleted tray

**High confidence · Code review**

- `supabase/migrations/20261223000200_trays.sql:338–343`
- `supabase/migrations/20261223000300_review_photo_cleanup.sql:102–119, 166–169`
- `src/features/log/api.ts:70–72`
- `app/(tabs)/log/new.tsx:86–89`

The new `abandon_tray` correctly releases the save key. However, if the Edge Function dies before calling it, the scheduled sweep marks the stale upload `deleting` without releasing its key.

A retry after the sweep, but before the hidden row is removed, receives `deleted`. The app treats that as a permanent refusal and generates another key.

The member can save again, so I would not block this slice over it.

**Change:** Release the original save key when the sweep retires an unsaved reservation, just as `abandon_tray` does. Add a pgTAP case covering a six-minute-old reservation, a sweep and an immediate retry.

### 3. The app can offer to resave a tray that was deliberately deleted

**High confidence · Code review**

- `src/features/log/api.ts:66–72`
- `app/(tabs)/log/new.tsx:81–89, 163–169`
- `src/features/log/messages.ts:8`

The server correctly rejects a replay of a deleted save. However, the app converts `deleted` to `refused`, retains the photo and generates a fresh save key.

If the original response was lost and the tray was deleted elsewhere, the member is told it was never saved and encouraged to try again. Another deliberate tap can recreate it.

The original automatic replay issue is fixed. This remaining case requires another user action.

**Change:** Return `deleted` separately, explain that the tray was deleted, clear the draft and require an explicit new logging action.

### 4. The scheduled-cleanup integration test can pass without the scheduled worker

**High confidence · Code review**

- `e2e/api/trays.mjs:166–170`
- `supabase/functions/save-tray/index.ts:100–102`

The test retries a save immediately before requesting the scheduled sweep. That save independently starts `sweepLater()`, which can finish the outstanding deletion before the scheduled worker does.

The pgTAP tests establish scheduling and token handling, but this API assertion does not independently prove recovery without app activity.

**Change:** Create an outstanding deletion after all request-triggered sweeps have finished. Verify it remains pending, invoke only the scheduled function, and verify both the database row and physical file disappear. Also exercise scheduled completion of a frozen account.

### 5. Expired links can briefly return after a delayed response

**Medium-high confidence · Code review**

- `src/features/log/usePhotoLinks.ts:43–54, 65–69`
- `src/features/log/api.ts:90–104`

The new recursive expiry timer fixes the original staggered-expiry problem.

However, a slow multi-batch response can contain links that have already expired. The hook installs the complete response before scheduling their removal. Foreground refreshes can also overlap earlier requests, allowing an older response to replace a newer one.

**Change:** Filter responses through `live(next, Date.now())` before installing them. Use a request counter to discard superseded responses. Test a delayed first batch and overlapping foreground refreshes.

### 6. The picker can still reach a pilot build

**High confidence · Code review**

- `src/features/log/photoLibrary.ts:9–17`
- `src/features/log/__tests__/photoLibrary.test.ts:25–41`
- `app/(tabs)/log/index.tsx:65–67`

A release build with `EXPO_PUBLIC_TEST_PHOTO_LIBRARY=on` enables the picker. The test named “does not exist in a pilot build” establishes the behaviour with the flag absent, without establishing that a pilot build cannot receive it.

I accept San's development and test exception.

**Change:** Enforce a build-profile restriction and fail pilot builds carrying the flag, or remove the picker entirely in 02b. Verify the actual distribution bundle before TestFlight.

### 7. The server still accepts an invalid JPEG

**High confidence · Reproduced**

- `supabase/functions/_shared/jpeg.ts:52–66, 77–85`
- `supabase/functions/save-tray/index.ts:53–54`

I reran the malformed JPEG check. The same 18-byte invalid image with declared 1080 × 1080 dimensions and an empty scan still passes `isCleanPhoto`.

The ordinary app preparation path re-encodes the image, so this primarily affects submissions outside that path.

**Change:** Use bounded server-side image decoding to confirm the photo is drawable. Add malformed-frame, empty-scan and truncated-image tests.

### 8. The required logging analytics event is still missing

**High confidence · Code review**

- `supabase/migrations/20261223000300_review_photo_cleanup.sql:148–151`
- `docs/analytics-events.md:41–42, 61, 88–94`

A successful save still records no `log` event. The pilot's retention calculation depends on those events.

**Change:** Queue one event transactionally on the first successful save, with a separate random `log_id` and stable delivery ID. Verify replay cannot queue a duplicate.

## First-review findings rechecked

| Previous finding | Second review |
|---|---|
| 1. Late upload after account deletion | **Partially fixed.** Ten-minute assumption remains. |
| 2. Cleanup requires app activity | **Fixed in implementation.** Independent scheduled sweep exists. Integration coverage needs improvement. |
| 3. Replay recreates deleted tray | **Fixed server-side.** Deleted keys survive tray removal. Client handling can improve. |
| 4. Interrupted preparation leaves originals | **Fixed for the reviewed paths.** Startup, session termination, picker failure and preparation cleanup are present. |
| 5. Invalid JPEG accepted | Still reproducible. |
| 6. Pilot picker restriction | Unchanged. |
| 7. Later batches outlive expiry | Original timer defect fixed. Delayed responses remain an edge case. |
| 8. Premature deletion message | Fixed. Pending removal and confirmed removal have separate messages. |
| 9. Missing analytics event | Unchanged. |

## Access, metadata and test integrity

- **Owner-only access:** The tray RLS policy, private bucket, service-only operations, authenticated caller identity and signed URL filtering look correct. I found no cross-account read or deletion path.
- **Overlapping saves:** The unique owner/save-key constraint and reservation locking handle ordinary concurrent retries. The account freeze serializes database save completion correctly.
- **Metadata:** I ran the shared JPEG stripping function against the supplied fixture. The output retained its dimensions and removed the EXIF, camera-name and comment markers I checked. I also inspected the installed picker and manipulator implementations against the cleanup paths.
- **Test integrity:** I found no existing assertion removed or weakened in `main...HEAD`. The mistyped-email Maestro change retains the final address assertion and adds an erasure check. The smoke script adds coverage.
- **Approved scope:** I accepted the ten categories, private-only logging, development/test picker and unchanged invite-switching bug.

## Verification performed

| Check | Result |
|---|---|
| `git diff main...HEAD` and relevant source inspection | Reviewed |
| `git diff --check main...HEAD` | Passed |
| JPEG fixture metadata stripping | Passed for inspected markers |
| Invalid JPEG acceptance | Reproduced |
| Typecheck, lint, Jest, pgTAP, Maestro and API scripts | Your reported passing results, not independently rerun |
| Live Storage timeout and account-deletion race | Not reproduced independently |

I kept the workspace read-only and made no changes.

Verdict: must fix 1
<!-- codex-2 end -->

### Replies to review 2 (Claude Code)

1. **Late uploads · fixed.** The ten-minute wait is gone. Storage records a photo in one transaction at the very end of an upload. A trigger inside that transaction now refuses the photo unless its tray is still `uploading`, and it locks the tray's row until Storage commits. Deleting an account closes its uploads first, so an upload either lands before the photos are listed and is removed, or is refused, however late it is. Tests: `18_tray_races` (two real sessions), `19_photo_cleanup`, and `trays.mjs`, which sends half a photo to the real Storage service, deletes the account, sends the rest, and finds the upload refused with no row and no file. The same slow upload to a waiting tray succeeds, so the test can tell the difference.
2. **Crashed save mistaken for a deleted one · fixed.** The sweep frees the save key too. Your six-minute case is in `19_photo_cleanup`.
3. **Offering to resave a deleted tray · fixed.** `deleted` is now its own answer. The app says the tray was already saved and has since been deleted, and clears the photo (`NewTrayScreen` and `api` tests).
4. **Scheduled clean-up test · fixed.** `trays.mjs` now sets up a waiting deletion and a stalled account deletion after other sweeps have ended, checks that both stay put, runs only the scheduled job, and checks rows, files and the account go.
5. **Expired links after a slow answer · fixed.** Links that have run out are dropped on arrival, and an older answer can't replace a newer one (two new `usePhotoLinks` tests).

**6, 7 and 8 wait for San:** Questions 9, 10 and 3.

## Codex review 3 (last) · 23 Dec 2026 · full reply, word for word

<!-- codex-3 start -->
I found **no remaining must-fix findings** in slice 02a. The late-upload race from review 2 is fixed at the database transaction level. The earlier fixes remain in place.

I found no direct path for another member to read a private tray, obtain its photo URL or delete it. I also found no weakened existing test.

## Must fix

None identified.

### Review 2's deletion race is fixed

**High confidence · Code review, supported by your reported integration results**

- `supabase/migrations/20261223000400_refuse_late_photos.sql:11–33, 140–158, 163–198`
- `supabase/functions/delete-account/index.ts:52–68, 102–119`
- `supabase/tests/18_tray_races.test.sql:53–70`
- `e2e/api/trays.mjs:230–238`

The new Storage trigger requires a matching tray that is still `uploading` and holds a shared row lock until the Storage transaction finishes.

That resolves both possible orderings.

- **The upload wins.** Account deletion waits for the transaction to commit, then finds the photo and removes it.
- **Deletion wins.** The reservation becomes `deleting`, or disappears with the account. The trigger refuses the late upload.

The scheduled account cleanup also closes outstanding reservations before removing accounts.

The integration test is materially stronger now. It establishes that a slow upload succeeds against a live reservation, then repeats the operation across account deletion and checks both Storage records and physical files.

I would close review 2's must-fix finding. Hosted Supabase compatibility remains an unverified deployment dependency.

## Can wait

### 1. The picker can still reach a pilot build

**High confidence · Code review**

- `src/features/log/photoLibrary.ts:9–17`
- `src/features/log/__tests__/photoLibrary.test.ts:25–41`
- `app/(tabs)/log/index.tsx:65–67`

A release build made with `EXPO_PUBLIC_TEST_PHOTO_LIBRARY=on` enables the picker. The existing test establishes what happens when the flag is absent. It cannot establish that the pilot build will never receive it.

I accept San's development and test exception.

**Change:** Remove the picker in 02b as planned, or enforce a test-only build profile and reject pilot builds containing the flag. Check the actual distribution bundle before TestFlight.

### 2. The server still accepts an invalid JPEG

**High confidence · Independently reproduced**

- `supabase/functions/_shared/jpeg.ts:52–66, 77–85`
- `supabase/functions/save-tray/index.ts:53–54`

I reran the malformed-image check. An 18-byte JPEG declaring 1080 × 1080 dimensions with an empty scan still passes `isCleanPhoto`.

The normal app preparation path re-encodes the image. This primarily affects submissions outside that path and could leave the submitting owner with an unusable photograph.

**Change:** Validate with a bounded image decoder before accepting the save. Cover empty scans, malformed frames and truncated image data.

### 3. The required logging analytics event is missing

**High confidence · Code review**

- `supabase/migrations/20261223000400_refuse_late_photos.sql:74–77`
- `docs/analytics-events.md:41–42, 88–95`

The final version of `finish_tray` saves the tray without queuing a `log` event. The pilot's retention and logging measurements depend on those events.

**Change:** Queue the event transactionally on the first successful save, with an independent random `log_id` and a stable delivery ID. Test that retries produce exactly one event.

Complete this before pilot measurement begins.

### 4. The one-time photo deletion notice is missing

**High confidence · Code review**

- `src/features/log/TrayPhoto.tsx:28–43`
- `src/features/log/messages.ts:14–15`
- `docs/privacy-rules.md:89–90`
- `docs/data-model.md:119, 143–144`

The tray screen correctly distinguishes pending removal from confirmed removal. However, someone who never reopens the affected tray receives no one-time notice that its photo was deleted.

This matters particularly in 02a because every unchecked photograph reaches the 24-hour cutoff. The data model acknowledges that notice tracking is deferred.

**Change:** Add the owner-only acknowledgement timestamp and show the notice once after confirmed removal. Keep the existing permanent label on the tray.

## Earlier fixes rechecked

| Finding | Third review |
|---|---|
| Late upload after account deletion | **Fixed** through the Storage trigger and row locking. |
| Cleanup requires subsequent app activity | **Fixed.** Independent scheduled cleanup remains in place. |
| Replaying a save recreates a deleted tray | **Fixed.** Deleted save keys survive tray removal. |
| Interrupted preparation leaves temporary originals | **Fixed for the reviewed paths.** Startup, session termination and picker-failure cleanup remain present. |
| Crashed reservation mistaken for deletion | **Fixed.** The sweep releases the original save key. |
| App encourages resaving a deleted tray | **Fixed.** The distinct `deleted` response clears the selected photo. |
| Scheduled cleanup integration test depends on app activity | **Fixed.** The revised test establishes pending work before invoking the scheduled functions. |
| Staggered expiry and delayed link responses | **Fixed.** Expired responses are filtered and superseded requests discarded. |
| Premature deletion confirmation in the UI | **Fixed.** Pending and confirmed removal have separate messages. |

These conclusions are based on source and test inspection.

## Access, metadata and test integrity

- **Owner-only access.** The tray RLS policy, private bucket, authenticated caller identification, service-only operations and photo URL filtering remain consistent with private logging.
- **Blocked users.** `supabase/tests/15_trays_access.test.sql:2, 69–78` uses a stranger to represent every other member. Add explicit blocked-user coverage when blocking exists.
- **Repeated and overlapping saves.** Reservation uniqueness, row locking, stale reservation replacement and deleted-key retention cover the reviewed retry paths.
- **Metadata.** I ran the shared JPEG stripping function against `e2e/media/tray.jpg`. The supplied fixture contained EXIF, the test camera name and the test comment. All three were absent afterwards.
- **Test integrity.** No existing assertion appeared weakened or removed. The mistyped-email flow retains its final address assertion and adds an erasure check. The API smoke changes add coverage.
- **Approved scope.** I accepted the ten categories, private-only logging, temporary development/test picker and unchanged invite-switching bug.

## Verification performed

| Check | Result |
|---|---|
| `git diff main...HEAD` | Reviewed |
| `git diff --check main...HEAD` | Passed |
| JPEG fixture metadata removal | Passed for inspected markers |
| Malformed JPEG acceptance | Reproduced |
| Typecheck, lint, Jest 102, pgTAP 652, Maestro 5/5 and both API scripts | Your reported passing results |
| Live Storage races and hosted trigger compatibility | Not independently executed |

I kept the workspace read-only and made no changes.

**Verdict: no must-fix findings**
<!-- codex-3 end -->

### Replies to review 3 (Claude Code)

No must-fix findings, so no code changed after this review. The four can-wait findings are left for San: Questions 9, 10, 3 and 11. Blocked-user tests come with blocking, which doesn't exist yet.
