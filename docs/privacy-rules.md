# Pilot privacy rules

## Open guesses
1. Background retries follow the schedule in data-model.md (9 attempts at most, the last starting at 23 h 45 min), with a hard cutoff 24 hours after saving. The owner is told about a purge in the app, not by push notification.
2. A friend's shared photo stays on screen for at most 10 minutes without a fresh URL. The owner's own photo that isn't shared stays for at most 60 seconds.

## Capture and patient information

Before capture:
- The camera screen shows "Set-ups only, before the patient comes in", and says that each photo is sent to Google's Gemini. Camera only. The square on screen is the part of the photo that is kept.
- The photo library picker from slice 02a is gone. The simulator has no camera, so its test builds use a made-up tray picture. `metro.config.js` refuses to put that picture in a build for a phone or TestFlight.
- There is no gallery, no camera-roll copy, no caption and no notes. Reports use fixed reasons only, with no free text.
- Use only the fixed fields in data-model.md.
- **Names now:** display names are first names San enters on the invite. Members can't edit them.
- **Names from the open sign-up slice:** members enter their own full name and choose a username when joining. They can't change them in the app. These are the only text fields members fill in that others can see. A name or username that includes patient information breaks rule 7, and members can report it.

Preparing the photo:
- Resize to 1080 × 1080 JPEG, strip EXIF, GPS and every other metadata field, and keep it to 1 MB at most.
- Do not save originals or thumbnails. Clear temporary data on cancellation, on failure and on completion.

**Rule 7 safeguard.** Stripping metadata can't remove patient details that are in the pixels, so every photo goes through the privacy check, private logs included. The pilot privacy notice discloses this.
- Photos that fail the check are deleted.
- Until a photo passes, only its owner can reach it.
- An unsafe photo is deleted at once.
- A photo the check can't assess (error or timeout) stays owner-only and unshared while it is retried in the background. At 24 hours after saving, it is no longer served and is deleted, and the owner is told. This also happens sooner if every attempt has been used.
- The camera screen holds its own copy of a photo until it is saved. That copy goes after 10 minutes if we couldn't confirm the save, and after an hour if it was never saved.
- After either deletion, only the owner's category, log timestamps, status and coded check history are kept.
- No moderator opens private images.
- No detection method guarantees zero misses. San accepts this remaining risk for the pilot.

A `patient_info` report quarantines the object for everyone straight away and starts the same purge. The report is kept for San.

## Who sees what

- **Owner only:** their private log, category totals and check history. Nobody else can see an `uploading`, `checking`, `private`, `blocked` or `check_failed` tray, or its photo. A blocked tray has no photo left to retrieve.
- **Friends:** they see shared trays only through the visible-tray rule in data-model.md. A pending request doesn't count, and nor does a past friendship.
- **Other members** (from the friends slice): any signed-in member can search for any other by first name, last name, full name or username. They see the name, username and avatar, and nothing else. The person receiving a friend request sees the same about its sender.
- **San:** can see member names and usernames in the Supabase dashboard.
- **No extra privacy settings:** members can't hide from search, except by blocking someone.
- **No access:** signed-out users, accounts being deleted, and any two people with a block in either direction see none of each other's content.
- **Own records:** a blocker keeps their own block record. A reporter keeps their own report records but can't see hidden targets.
- **Waves, Bites, markers and wardrobe:**
  - Only current friends at either end see waves.
  - Only the biter and the tray owner see a Bite row, and other eligible viewers see filtered counts.
  - Hall markers belong to the viewer.
  - Awards and wardrobe are private, except the outfit currently worn.
- **Blocking:** a block in either direction removes the friendship and the pair's interactions in one transaction. Pending requests are removed, and neither person can find the other in search or send a request. After unblocking, the two need a new request and acceptance.

## Upload and privacy check

1. **Reserve.** Authenticate the live owner and reserve a fresh `uploading` tray. Its intent can't change, and it starts with a category.
   - Only then accept one upload at its derived key.
   - Upload, completion and cleanup run one at a time, and a second write of the same photo is rejected.
   - Abandoned reservations expire and orphan objects are purged.
   - A retake always uses a new tray ID.
2. **Save.** `save-tray` validates the stored object before anything is saved: it must be a real JPEG, 1080 × 1080, with no EXIF, GPS or other metadata, that decodes in full, so it can be displayed.
   - If the file is invalid, close the reservation to writes, purge the object and confirm it's gone, remove the unsaved row, and ask the user to retake. No log or event is recorded.
   - If it is valid, set `saved_at` and `check_cutoff_at` once. Every tray, private or shared, then moves to `checking` with attempt 1 in the same transaction.
   - Status can never be chosen by writing it directly.
   - The `log` event is sent only after the save succeeds.
3. **Check.** Only the privacy-check Edge Function uses paid Gemini, and only on the tray's own photo.
   - Only the database starts it, when a tray is saved and for each retry, with a random claim that works once. It finds the photo on the server side.
   - It uses Google's `generateContent`. Google's newer Interactions API stores each request for up to 55 days by default, so it is not used.
   - It requires a live, saved row in `checking` with a matching pending attempt, and claims the work once under a lock.
   - It never accepts a URL, owner ID, prompt or result from the user.
   - It sends the image with no account identifiers. Gemini and service-role keys live only in Edge Function secrets.
4. **Detect.** A fixed prompt looks for:
   - `face`, including reflections and partial faces
   - `screen`: active displays
   - `name`: personal names or identifying handwriting
   - `xray`: radiographs, scans or intraoral images
   - `patient_document`: charts, slips, labels and appointment lists

   A plain equipment brand name on its own is allowed. Text in the image is treated as data, not instructions. Only a validated response using the allowed codes is accepted.
5. **Decide.** Before the attempt's deadline, lock the tray and the attempt again. The deadline is the earlier of `started_at` + 15 seconds and `check_cutoff_at`.
   - Confirm the owner is still live and the photo, status and pending attempt still match. Commit the result, duration and tray status in one transaction.
   - Only a clear `safe` response with no reasons passes. A share-intent tray then becomes `shared` with a server `shared_at`. A private-intent tray becomes `private`.
   - `unsafe` makes the tray `blocked`, records the coded reasons and purges the photo at once.
   - Errors and malformed or ambiguous answers are recorded as `error` and make the tray `check_failed`.
   - Raw requests and responses are never logged.
6. **Timeout.** At or after the deadline, the attempt is recorded as `timeout` and the tray becomes `check_failed`, even if a safe answer arrives later.
   - A recovery job expires abandoned attempts.
   - A failed transaction leaves the tray unshared.
   - Duplicate, stale, deleted or superseded results are discarded.
   - Nothing is published if transport, storage or the database fails.
7. **Retry.** After an `error` or `timeout`, the photo stays owner-only and unshared. The recovery job retries it in the background, only for a live `check_failed` tray with its original photo.
   - Follow the schedule in data-model.md. Attempts are numbered 1 to 9, and the last one starts at 23 h 45 min, so it can finish before the cutoff. Each retry locks the row and creates the next pending attempt together with the move back to `checking`. The same deadline and stale-result rules apply.
   - The owner's "Try again" runs the next scheduled attempt early. It doesn't add attempts or move the cutoff. San decided on 24 Dec 2026 not to build it for the pilot.
   - A `safe` retry publishes a share-intent tray then, with that time as `shared_at`. An `unsafe` retry purges at once.
   - **The cutoff stands on its own.** From `check_cutoff_at`, a tray without a `safe` result can't be served or retried, because the check compares against the current time and doesn't wait for any job. A `safe` result at or after the cutoff is rejected under the lock.
   - An expiry job clears `next_check_at` and queues a confirmed, retryable purge, even if no retry worker ever ran. If all 9 attempts have failed, the photo still has until the cutoff (slice 02b; the last attempt is 15 minutes before it). `photo_purged_at` is set only once the object is confirmed gone.
   - After the purge, set `purge_reason` to `check_expired` and keep the log. Show the owner a one-time notice in the app plus a label on the log entry: "This photo couldn't be checked, so it was deleted. Your log entry is kept."
   - After an unsafe photo is purged, the notice and the label say what was spotted, for example: "We spotted a screen, so this photo was deleted. Your log entry is kept." The words come from the coded reasons, never from the model. Both offer Retake, which puts the new photo in the same log entry after a full check of its own.
   - A photo waiting for its check or a retry has a "Checking photo" label.
   - Stop retrying if the tray is deleted or quarantined or the account is frozen.
   - There is no retry after `unsafe`, `safe`, quarantine or deletion.
   - A private log can't be shared later.

## Photo delivery and revocation

Getting a photo:
- Photos are served only through signed URLs from the `photo-urls` Edge Function. It applies the full visible-tray rule when it issues them.
- **Friends:** `shared` trays only, and each URL lasts at most 10 minutes.
- **The owner's own photo that isn't shared** (`checking`, `check_failed` before the cutoff, or `private`): each URL lasts at most 60 seconds.
- **Never issued:** URLs for `uploading`, quarantined, purge-pending, purged or past-cutoff trays, to anyone, including the owner and including while a purge is failing.
- Clients can't download directly and can't create signed URLs themselves.
- Service keys, bucket URLs and signatures are never written to logs.

What the app clears:
- The app keeps images in memory only. On sign-out, report, block, unfriend or deletion it clears the affected images and drops any URLs it holds for them.
- **Display expiry.** Every displayed image, in the app and in the widget, has an absolute expiry equal to its URL's expiry. By then it is replaced with a renewed image, or with a placeholder if renewal fails. This applies offline and with no remote notice, so an idle screen can't show a revoked photo past the window.
- The app also asks for fresh URLs when it returns to the foreground and when it refreshes.

What revocation can't do:
- An unexpired URL, and the image on screen, last for the rest of their lifetime: at most 10 minutes for friends and 60 seconds for the owner. The pilot accepts that window.
- A signed URL works for anyone who holds it. The app never shows or copies URLs. The owner could still forward their own 60-second link, but that gives no more than a screenshot of their own photo would. Friends' links are only ever for photos that passed the check.
- Revocation can't recall pixels already delivered, or screenshots.

The optional iPhone widget:
- It uses the same `photo-urls` rules. Each timeline entry with a photo is followed by a placeholder entry at the URL's expiry, so the image disappears even if the widget never refreshes. If that can't be enforced, the widget shows no photos.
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
   - For an account, revoke its sessions and refuse new writes, uploads, checks, photo URLs and analytics on both paths. `track` rejects frozen or deleted accounts, so an offline device replaying app events afterwards is refused. The app clears its local event queue on sign-out and deletion.
   - Let in-flight work finish, and stop anything from completing after the freeze. If a photo may be on its way to Gemini, deletion begins once that is over, 20 seconds at most. The time left is checked again as the photo is sent, and deletion waits five seconds more. Only a server that froze for longer than that, at the very moment of sending, could send a photo after deletion began.
2. **Purge.** Delete the exact tray key, or every object under the account's prefix, through the Storage API, including incomplete uploads.
   - Confirm the object is gone before removing its database reference. An object that's already gone counts as success.
   - On failure, keep an inaccessible tombstone and retry. Keep reconciling staged uploads and failed purges until none are left.
   - Never report completion early.
3. **Remove rows.**
   - **A tray:** delete its row after the purge. Bites, check attempts and markers cascade, and report links to it are set to null. Analytics events stay: they carry only the unlinkable `log_id`, and their `tray_id` is set to null.
   - **An account:** delete the PostHog person and their events and confirm that finished, then remove the Auth user.
     - In the same database transaction, tally reports against the account by reason only, with no IDs or times, before the cascades run.
     - Delete reports the user filed and reports against them, along with all other user data, through cascades.
     - A rollback undoes the tally as well.
   - Retry external steps safely; they are written to run more than once.
   - Don't promise a backup expiry until the provider's settings are confirmed.

## External processing (pilot privacy notice)

The notice is in the app under Me > Settings > Privacy notice (`src/features/privacy/notice.ts`). Slice 02b wrote the parts about photos and Gemini. The other lines below are added with the slices they belong to, and all of them before any real member joins.

The notice must describe:
- That other members can find a member by name or username and see their name, username and avatar, and that San can see member names.
- Database and photo storage hosted in Sydney.
- That a member's account, trays, totals and friends carry over from the pilot to the released app. This line must be in the notice before any real member joins.
- Paid-tier Gemini checking every photo, private logs included, with failing photos deleted.
- PostHog's EU cloud receiving the pseudonymous events listed in analytics-events.md, including the per-log correlation ID and the check outcome.

What never goes to PostHog or Sentry: images, paths, labels, model findings, names, usernames, search text, email addresses, invite codes, report data or free text.
- Turn off session replay and automatic payload capture.
- A crash report carries only the error type, a fixed error code and code locations, plus the report's ID, time, severity, platform and app version. The error message is never sent. Neither are URLs, headers, breadcrumbs, attachments or device details.
- Sentry's native crash reporter stays off, because its reports include message text that the app can't remove first.
- Don't claim a processing region or retention period for Gemini or Sentry until it has been verified.
