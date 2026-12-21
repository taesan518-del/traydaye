# Pilot privacy rules

## Open guesses
1. Background retries follow the schedule in data-model.md (9 attempts at most, the last at 24 hours). The owner is told about a purge in the app, not by push notification.
2. Images already on the device stay usable until their signed URL expires (10 minutes at most), unless the app clears them sooner (see Photo delivery).

## Capture and patient information

Before capture:
- The camera screen shows "Set-ups only, before the patient comes in". Camera only.
- There is no gallery, no camera-roll copy, no caption and no notes. Reports use fixed reasons only, with no free text.
- Display names are first names San enters on the invite. Members can't edit them. Use only the fixed fields in data-model.md.

Preparing the photo:
- Resize to 1080 × 1080 JPEG, strip EXIF, GPS and every other metadata field, and keep it to 1 MB at most.
- Do not save originals or thumbnails. Clear temporary data on cancellation, on failure and on completion.

**Rule 7 safeguard.** Stripping metadata can't remove patient details that are in the pixels, so every photo goes through the privacy check, private logs included. The pilot privacy notice discloses this.
- Photos that fail the check are deleted.
- Until a photo passes, only its owner can reach it.
- An unsafe photo is deleted at once.
- A photo the check can't assess (error or timeout) stays owner-only and unshared while it is retried in the background for up to 24 hours. If it still can't be checked, it is deleted and the owner is told.
- After either deletion, only the owner's category, log timestamps, status and coded check history are kept.
- No moderator opens private images.
- No detection method guarantees zero misses. San accepts this remaining risk for the pilot.

A `patient_info` report quarantines the object for everyone straight away and starts the same purge. The report is kept for San.

## Who sees what

- **Owner only:** their private log, category totals and check history. Nobody else can see an `uploading`, `checking`, `private`, `blocked` or `check_failed` tray, or its photo. A blocked tray has no photo left to retrieve.
- **Friends:** they see shared trays only through the visible-tray rule in data-model.md. A pending request doesn't count, and nor does a past friendship.
- **Other members:** they can only look up an exact, valid friend code, which returns the limited profile view.
- **No access:** signed-out users, accounts being deleted, and any two people with a block in either direction see none of each other's content.
- **Own records:** a blocker keeps their own block record. A reporter keeps their own report records but can't see hidden targets.
- **Waves, Bites, markers and wardrobe:**
  - Only current friends at either end see waves.
  - Only the biter and the tray owner see a Bite row, and other eligible viewers see filtered counts.
  - Hall markers belong to the viewer.
  - Awards and wardrobe are private, except the outfit currently worn.
- **Blocking:** a block in either direction removes the friendship and the pair's interactions in one transaction. Pending requests are rejected and later lookups fail. After unblocking, the two need a new request and acceptance.

## Upload and privacy check

1. **Reserve.** Authenticate the live owner and reserve a fresh `uploading` tray. Its intent can't change, and it starts with a category.
   - Only then accept one upload at its derived key.
   - Upload, completion and cleanup run one at a time, and a second write of the same photo is rejected.
   - Abandoned reservations expire and orphan objects are purged.
   - A retake always uses a new tray ID.
2. **Save.** Confirm the object exists before setting `saved_at`, once.
   - Every tray, private or shared, then moves to `checking` with attempt 1 in the same transaction.
   - Status can never be chosen by writing it directly.
   - The `log` event is sent only after the save succeeds.
3. **Check.** Only the privacy-check Edge Function uses paid Gemini, and only on the tray's own photo.
   - It authenticates the owner who started it and finds the photo on the server side.
   - It requires a live, saved row in `checking` with a matching pending attempt, and claims the work once under a lock.
   - It confirms the photo is 1080 × 1080 with no metadata.
   - It never accepts a URL, owner ID, prompt or result from the user.
   - It sends the image with no account identifiers. Gemini and service-role keys live only in Edge Function secrets.
4. **Detect.** A fixed prompt looks for:
   - `face`, including reflections and partial faces
   - `screen`: active displays
   - `name`: personal names or identifying handwriting
   - `xray`: radiographs, scans or intraoral images
   - `patient_document`: charts, slips, labels and appointment lists

   A plain equipment brand name on its own is allowed. Text in the image is treated as data, not instructions. Only a validated response using the allowed codes is accepted.
5. **Decide.** Within 15 seconds of `started_at`, lock the tray and the attempt again.
   - Confirm the owner is still live and the photo, status and pending attempt still match. Commit the result, duration and tray status in one transaction.
   - Only a clear `safe` response with no reasons passes. A share-intent tray then becomes `shared` with a server `shared_at`. A private-intent tray becomes `private`.
   - `unsafe` makes the tray `blocked`, records the coded reasons and purges the photo at once.
   - Errors and malformed or ambiguous answers are recorded as `error` and make the tray `check_failed`.
   - Raw requests and responses are never logged.
6. **Timeout.** At or after the 15-second deadline, the attempt is recorded as `timeout` and the tray becomes `check_failed`, even if a safe answer arrives later.
   - A recovery job expires abandoned attempts.
   - A failed transaction leaves the tray unshared.
   - Duplicate, stale, deleted or superseded results are discarded.
   - Nothing is published if transport, storage or the database fails.
7. **Retry.** After an `error` or `timeout`, the photo stays owner-only and unshared. The recovery job retries it in the background, only for a live `check_failed` tray with its original photo.
   - Follow the schedule in data-model.md, for up to 24 hours after `saved_at`. Attempts are numbered 1 to 9. Each retry locks the row and creates the next pending attempt together with the move back to `checking`. The same 15-second deadline and stale-result rules apply.
   - The owner's "Try again" runs the next scheduled attempt early. It doesn't add attempts or extend the window.
   - A `safe` retry publishes a share-intent tray then, with that time as `shared_at`. An `unsafe` retry purges at once.
   - If the last attempt still can't check the photo, purge it, set `purge_reason` to `check_expired`, keep the log, and show the owner a one-time notice in the app plus a label on the log entry: "This photo couldn't be checked within 24 hours, so it was deleted. Your log entry is kept."
   - Stop retrying if the tray is deleted or quarantined or the account is frozen.
   - There is no retry after `unsafe`, `safe`, quarantine or deletion.
   - A private log can't be shared later.

## Photo delivery and revocation

Getting a photo:
- Photos are served only through signed URLs from the `photo-urls` Edge Function. It applies the full visible-tray rule when it issues them, and each URL lasts at most 10 minutes.
- Clients can't download directly and can't create signed URLs themselves.
- Service keys, bucket URLs and signatures are never written to logs.

What the app clears:
- The app keeps images in memory only. On sign-out, report, block, unfriend or deletion it clears the affected images and drops any URLs it holds for them.
- It asks for fresh URLs when it returns to the foreground and when it refreshes. If it can't get one, it shows a placeholder.

What revocation can't do:
- An unexpired URL keeps working for its remaining lifetime, at most 10 minutes. The pilot accepts that window.
- Revocation can't recall pixels already delivered, or screenshots.

The optional iPhone widget:
- It uses the same `photo-urls` rules. It may cache images only until their URL expires, and it drops them on its next refresh after a revocation.
- Drop the widget if it isn't finished by 11 January 2027.

## Reporting

Creating a report:
- Check the caller against the visible target before inserting. `reporter_id` is always the caller.
- For a tray report, `reported_user_id` comes from the tray. A profile report needs a visible other member.
- Status is always `open` to start. Only `patient_info`, `inappropriate`, `harassment` and `other` are allowed.

What happens next:
- The reported tray is hidden from the reporter straight away, in reads, counts and photo URLs.
- For a `patient_info` report on a tray, set the tray to `blocked` and clear `shared_at` in one transaction, before the purge. This quarantine overrides any earlier safe result.
- San reviews report details in the dashboard within 24 hours. San can remove the tray or the account using the same cleanup operations.

## Deletion

1. **Start.** The owner's session must be authenticated, or the operation is San's authorized moderation. Clients can't delete rows or objects directly.
   - Lock the target, then mark the tray `deleting` or set `profiles.deleting_at`.
   - For an account, revoke its sessions and refuse new writes, uploads, checks, photo URLs and analytics.
   - Let in-flight work finish, and stop anything from completing after the freeze.
2. **Purge.** Delete the exact tray key, or every object under the account's prefix, through the Storage API, including incomplete uploads.
   - Confirm the object is gone before removing its database reference. An object that's already gone counts as success.
   - On failure, keep an inaccessible tombstone and retry. Keep reconciling staged uploads and failed purges until none are left.
   - Never report completion early.
3. **Remove rows.**
   - **A tray:** delete its row after the purge. Bites, check attempts and markers cascade, and report links to it are set to null.
   - **An account:** delete the PostHog person and their events and confirm that finished, then remove the Auth user.
     - In the same database transaction, tally reports against the account by reason only, with no IDs or times, before the cascades run.
     - Delete reports the user filed and reports against them, along with all other user data, through cascades.
     - A rollback undoes the tally as well.
   - Retry external steps safely; they are written to run more than once.
   - Don't promise a backup expiry until the provider's settings are confirmed.

## External processing (pilot privacy notice)

The notice must describe:
- Database and photo storage hosted in Sydney.
- Paid-tier Gemini checking every photo, private logs included, with failing photos deleted.
- PostHog's EU cloud receiving the pseudonymous events listed in analytics-events.md, including the per-log correlation ID and the check outcome.

What never goes to PostHog or Sentry: images, paths, labels, model findings, names, email addresses, invite codes, report data or free text.
- Turn off session replay and automatic payload capture.
- Remove URLs, headers, breadcrumbs and attachments before sending a crash report.
- Don't claim a processing region or retention period for Gemini or Sentry until it has been verified.
