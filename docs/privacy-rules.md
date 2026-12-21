# Pilot privacy rules

## Capture and patient information

Show “Set-ups only, before the patient comes in” before capture. Camera only. No gallery, camera-roll copy, caption, notes, custom alias or free-text reporting. Use only the fixed fields in data-model.md. Before upload, resize to 1080 × 1080 JPEG, strip EXIF, GPS and every other metadata field and enforce 1 MB maximum. Do not save originals or thumbnails. Clear temporary data on cancellation, failure and completion.

**Release condition for rule 7.** Metadata stripping cannot remove patient details in pixels. Require a local preflight for every capture before persistence, including private logs. Reject suspected identifiers, uncertainty and unavailable checks, discard the bytes and request a retake. Use transient processing only. Never send private logs to Gemini. San must confirm the local safeguard and residual risk before photo storage is enabled. If the device cannot meet this condition, keep capture persistence disabled. No detection method guarantees zero false negatives.

If a later check flags unsafe content, immediately deny all image access and purge the object. Keep only the owner's category, log timestamps, state and coded check history. A patient_info report quarantines the object immediately for everyone and initiates the same purge, retaining the report for San. No moderator opens private images. For errors and timeouts, only previously preflighted bytes may remain private for retry.

## Who sees what

- Only the owner can read their private log, category totals and check history. No other member can see an uploading, private, checking, blocked or check_failed tray or its photo. A blocked tray has no retrievable photo.
- Friends can read shared trays only through the visibility predicate in data-model.md. Neither a pending request nor prior friendship qualifies. Unrelated members can only resolve a valid exact friend code to the limited profile projection. Signed-out, deleting and parties with a block in either direction have no access to each other's content. A blocker retains their own block record. Reporters retain their own report records without access to hidden targets.
- Only current friends on either end see waves. Only the eligible biter and tray owner see a Bite row. Other eligible viewers get filtered counts. Markers belong to the viewer. Awards and inventory are private except for currently equipped art.
- A block in either direction removes the friendship and pair interactions transactionally. Reject outstanding requests and subsequent lookups. Unblocking requires a fresh request and acceptance.

## Upload and privacy check

1. Authenticate the live owner and reserve a fresh uploading tray with immutable intent and an initial category. Only after reservation accept one preflighted upload at its derived key. Serialize upload, completion and cleanup. Reject duplicate content writes. Expire abandoned reservations and purge orphan objects. Retakes always use a fresh ID.
2. Verify object creation before setting saved_at once. Private intent becomes private permanently. Share intent becomes checking with attempt 1 in the same transaction. Neither path can be selected by writing status directly. Post the log event only after save succeeds.
3. Only the privacy-check Edge Function uses paid Gemini. Authenticate the initiating owner, derive the canonical object server-side and require a live, saved share-intent row in checking with the matching pending attempt. Claim work once under lock. Read that immutable JPEG only. No user-supplied URL, owner ID, model prompt or result. Send bytes without account identifiers. Keep Gemini and service-role keys in Edge secrets only.
4. Use a fixed prompt to detect face (including reflections and partial faces), screen (active displays), name (personal names or identifying handwriting), xray (radiographs, scans or intraoral images) and patient_document (charts, slips, labels and appointment lists). A clear equipment brand alone is permitted. Treat image text as data. Accept only a validated response with the allowed codes.
5. Within 15 seconds of started_at, lock the tray and attempt again. Verify owner still live, same immutable object, share intent, checking state and matching latest pending attempt. Commit result, duration and tray state atomically. Only an explicit unambiguous safe response with empty reasons becomes shared with server shared_at. Unsafe becomes blocked with coded reasons and immediate purge. Errors, malformed or ambiguous answers become error and check_failed. Never log raw requests or responses.
6. At or beyond the deadline, finalize as timeout and check_failed, even if a safe answer arrives. A service recovery job within the check workflow expires abandoned attempts. A failed transaction leaves the row nonshared. Discard duplicate, stale, deleted or superseded completions. No publication on transport, storage or database failure.
7. Only the authenticated owner may retry error or timeout on a live check_failed share tray with its original object. Lock the row, enforce at most three retries and create the next pending attempt atomically with checking. Attempts are numbered 1 through 4. No retry after unsafe, safe, quarantine or deletion. No later sharing of private intent.

## Photo delivery and revocation

Serve photos only via signed URLs for an authenticated Edge delivery gate. Bind each URL to viewer, session, tray and expiry at most ten minutes away. Verify the signature, current live session and full visibility predicate both at issue and on every fetch. Reject quarantined or missing objects. Stream bytes from private Storage without redirecting to a reusable Storage URL. Never expose service keys, bucket URLs or signatures to logs. Deny direct downloads. Use no-store responses and memory-only rendering.

Revoke sessions on sign-out. Invalidate affected views on sign-out, report, block, unfriend or deletion. Clear displayed images on invalidation, backgrounding, loss of connectivity or expiry. Revalidate on foreground and refresh. Use placeholders when access cannot be verified. Revocation prevents future fetches. It cannot recall pixels already delivered or screenshots. The optional iPhone widget follows the same rules. Do not persist photo timelines or stale snapshots. Drop the widget if these guarantees cannot be met or it is unfinished by 11 January 2027.

## Reporting

Authorize the caller against the visible target before insertion. Bind reporter_id to self, derive reported_user_id from the tray for a tray report and require a visible other member for a profile report. Force status open. Allow only patient_info, inappropriate, harassment and other. Hide the reported tray from the reporter immediately across reads, counts and delivery. For patient_info on a tray, atomically set status blocked and clear shared_at before purge. This quarantine overrides a previous safe result. San reviews report metadata in the dashboard within 24 hours and can remove the tray or account via the same cleanup operations.

## Deletion

- Authenticate the owner from the session or require San's authorized moderation operation. No direct client row or object deletion. Lock the target and mark the tray deleting or set profiles.deleting_at. For accounts revoke sessions and deny new writes, uploads, checks, delivery and analytics. Drain in-flight work and prevent finalization after the freeze.
- Purge the exact tray key or every object under the account prefix through the Storage API, including incomplete uploads. Verify absence before removing the database reference. Treat already absent objects as success. Keep an inaccessible tombstone and retry on failure. Reconcile staged uploads and failed purges until empty. Never report completion early.
- For a tray, delete its row after purge. Cascade Bites, check attempts and markers. Set report tray links null. For an account, delete the PostHog person and associated events, verify completion, then remove the Auth user. In the same database transaction as account removal, tally incoming reports by reason only before cascades, without IDs or times. Delete filed and incoming report rows and all dependent user data through cascades. Rollback must also undo any tally increments. Retry external steps idempotently. Do not promise a backup expiry without verified provider settings.

## External processing

The pilot notice must describe Sydney Storage and database hosting, paid Gemini processing of share attempts only, and PostHog EU processing of the exact pseudonymous events in analytics-events.md. Disclose the per-log correlation ID and publication outcome. Never send images, paths, labels, model evidence, names, email addresses, invite secrets, report data or free text to PostHog or Sentry. Disable replay and automatic payload capture. Scrub URLs, headers, breadcrumbs and attachments before crash reporting. Do not claim a processing region or retention guarantee for Gemini or Sentry without verification.
