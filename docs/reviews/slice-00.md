# Slice 00 design review

Reviewed main at `8735797` against AGENTS.md and docs/spec.md. Section references below are to the three drafts in docs/. These findings concern the written contracts. There is no implementation in this checkout.

## 1. Privacy and deletion

### Blocker 1 — A safe result can cover different bytes
**data-model.md · trays, Storage** and **privacy-rules.md · The privacy check, Deletion**

An owner can delete the object under a shared row and insert a new JPEG at the same key. Friends can now read unchecked bytes. The same swap during a check invalidates its result. A caller-supplied photo_path also need not match the row.

Derive one bucket-relative key from immutable owner and server-generated tray IDs. Create the row first, then allow one upload to that exact empty key. Deny client overwrite, move, upsert and independent object deletion. Never reuse keys. Bind the safe decision to the exact stored object checked. Retakes require a fresh tray. Delete through a coordinated operation only.

### Blocker 2 — The service can publish the wrong tray
**privacy-rules.md · The privacy check** and **data-model.md · trays, privacy_checks**

The result mapping correctly keeps unsafe, ambiguous, error and timeout responses private. It never states how the privileged function rejects another user's ID, a private intent, or a late safe response after timeout. The upload sequence also says to create a checking row even though Storage requires an existing row.

Authenticate the owner, load the canonical row and object server-side and require share intent and a current checking attempt. Private rows never enter this process. Atomically record the decision and publish only on an explicit safe response for that still-current attempt within the deadline. Expire abandoned attempts privately. Reject stale completions, concurrent retries and retries of unsafe results. Only the owner can restart an eligible failed check.

### Blocker 3 — Storage access can outlive permission
**data-model.md · Storage** and **privacy-rules.md · Who sees what, Deletion**

Direct object read permission does not enforce signed-only delivery or the ten-minute limit. A previously issued bearer link can survive a block or unfriend. The widget can keep showing old pixels even longer.

Deny direct client downloads and arbitrary signing. Use an authenticated signing operation with a ten-minute maximum and the same current visibility checks as tray reads. Enforce revocation on fetch through an authenticated delivery gate or invalidate outstanding access on visibility loss. Define cache expiry and clear app and widget content on sign-out, block, unfriend, report and deletion. Show a placeholder when access cannot be renewed.

### Blocker 4 — Patient information can persist
**data-model.md · profiles, trays, privacy_checks** and **privacy-rules.md · Guesses, The privacy check**

The fixed categories and report reasons are appropriate. A length-only display name can still contain a patient name. Arbitrary outfit JSON keys and unconstrained reason strings can carry text. More fundamentally, unchecked private photos and known unsafe photos remain stored even when they contain identifiers. Metadata stripping cannot remove text in pixels.

Use generated aliases or approved member names, restrict outfit keys and values to defined slots and owned item IDs, and validate reasons against the five fixed codes. Never persist model prose. Show “Set-ups only, before the patient comes in” before capture. San must reconcile rule 7 with private photo retention before implementation. Under a literal ban, prevent identifiable images entering persistent storage, discard unsafe captures and retain only non-identifying log data. Do not silently send private logs to Gemini.

### Blocker 5 — Account deletion has conflicting outcomes
**privacy-rules.md · Deletion** and **data-model.md · Conventions, reports, Storage**

Deletion explicitly includes the Storage folder and Auth rows, but an upload racing the folder purge can leave an orphan. A direct tray row delete can lose the cleanup reference. Cascading reported_user_id deletes reports the privacy rules say survive. Nulling only tray_id would still leave user identifiers.

Require owner authentication, freeze writes and checks, revoke visibility, purge all objects through Storage and verify completion before removing the account. Make partial failures retryable, including PostHog cleanup. Apply equivalent cleanup to single trays and dashboard removals. Delete filed reports and retain only an unlinked reason for reports about the deleted user, with explicit foreign key actions matching that decision.

### Blocker 6 — A report does not hide the tray
**privacy-rules.md · Reporting** and **data-model.md · reports, trays, Storage**

A reporter remains a friend with read access. Nothing excludes the reported tray from feed, hall, widget, counts or photo access. Clients can also supply an initial moderation status or a reported user unrelated to the tray.

Exclude trays reported by the viewer from all visibility checks immediately. Bind reporter to the caller, derive the target from the visible tray for tray reports, validate profile targets separately and force initial status open.

## 2. Pilot coverage

### Must fix 7 — Hidden rewards are discoverable
**data-model.md · outfit_items, user_outfit_items, achievements, user_achievements**

Every signed-in member can enumerate achievement item names and assets before earning them. The award rows themselves are correctly restricted. Specify whether the surprise includes the reward. Keep unearned reward metadata hidden where required and expose only the rendering data needed for visible outfits. Require each manual award to reference a valid achievement item and grant it atomically.

### Must fix 8 — A wave back conflicts with the limit
**data-model.md · Guesses, waves** and **analytics-events.md · Events**

One wave per unordered pair per 24 hours prevents a reply in the very window used for is_wave_back. If replies are intended, enforce the limit per direction using server time and compute the flag from a prior reverse wave. Otherwise remove the unreachable flag.

The remaining pilot features have a plausible data source, subject to the blockers. Owner categories support private counts. Feed and hall can use shared_at with a stable ID tie-breaker and hall_seen. Starter grants include sunglasses. Bite appearance, sounds and haptics need no database rows. The optional iPhone widget must use the same visibility rules and retain the 11 January cutoff. No explicitly excluded feature was found. Friend-code lookup must stay exact-match only. Social pushes are an unconfirmed addition and need San's scope decision before build.

## 3. Row-level security

### Blocker 9 — Friendship can be forged by changing endpoints
**data-model.md · friendships, blocks, Conventions**

An addressee allowed to update a row to accepted could replace the requester with a victim unless endpoints are immutable. A block trigger alone also leaves a race with acceptance.

Allow only the original addressee to change pending to accepted with both IDs fixed. Derive requester from authentication, require the intended code/link flow, serialize against blocks and recheck both directions. Make block creation and friendship removal atomic. Unblocking must never revive a relationship.

### Blocker 10 — Historical interactions bypass current visibility
**data-model.md · waves, bites, hall_seen** and **privacy-rules.md · Who sees what**

Sender or recipient access keeps old waves visible after blocking. A former friend can still read their own Bite. Viewer-only hall_seen writes can probe a guessed private tray ID through foreign key success and retain markers after access ends.

Require current friendship without either block for wave reads. Require current tray visibility for Bite and marker access, including writes, and hide blocked actors in both directions. Bind actor IDs to the caller and make marker keys immutable. Test reads and writes again after block, unfriend and report.

### Blocker 11 — Privileged lookups lack caller and row restrictions
**data-model.md · Conventions, profiles, bites**

“Anyone else” includes signed-out callers, contrary to the profile matrix. Public pair helpers could disclose arbitrary relationships. The count function has no explicit per-ID visibility or blocked-biter filter.

Deny anonymous execution. Keep pair helpers internal. Derive the viewer from authentication, limit code lookup to an exact unblocked match and return only the specified projection. Restrict friend_code itself to its owner. For each requested tray, count only on currently visible shared trays and exclude actors blocked in either direction with the viewer or owner. Make inaccessible IDs indistinguishable from missing IDs.

### Must fix 12 — Complete the operation and test contract
**data-model.md · Conventions, Tables, Storage**

Default deny resolves omitted operations, but “write” and “service only” leave the intended mutations unclear. State SELECT, INSERT, UPDATE and DELETE separately or define shorthand for all tables. Specify immutable columns, server timestamps, required non-null fields and old/new row checks. In particular, restrict check history to service inserts and cascades, bind push token changes to self and revoke stale device associations on logout. Make cohort redemption atomic and single-use.

The remaining scopes are consistent under default deny. Profiles and trays restrict self updates, blocks belong to the blocker, cohort invites are service-only, grants and awards are self-readable, and catalog changes are privileged. Require pgTAP coverage for all 15 tables, Storage and RPCs with owner, friend, stranger, both block directions and anonymous callers. Include attempted endpoint changes, object replacement, mixed visible/private count IDs and late safe results.

## 4. Analytics

### Blocker 13 — Photo-derived details cross the stated boundary
**analytics-events.md · Rules, Events** and **privacy-rules.md · The privacy check, Data stored outside Australia**

No explicit email, name or image field appears. However, share sends detection reasons about image contents as unrestricted strings. Tray IDs and procedure categories also link private activity to individual accounts despite the promise that nothing about a photo goes to PostHog. Wave recipient IDs disclose another member's identity and can remain on the sender's events after account deletion.

Omit reasons, categories and recipient IDs from analytics. Use an opaque per-log correlation ID unrelated to the storage path for log and share. Document the permitted outcome metadata in both drafts and the notice. Enforce a strict event allowlist on app and server, including SDK defaults. Exclude model output, URLs, codes and arbitrary text from analytics and crash reports.

### Must fix 14 — Event delivery and metric definitions are incomplete
**analytics-events.md · Rules, Events** and **data-model.md · trays, privacy_checks**

All six requested events have named triggers and typed fields. The server lacks a specified source for the originating app version and platform. Saving a row before upload can count an abandoned log. A first-screen trigger can miss a created account. Retries inflate shares if every result counts. No definition fixes the active population or the final day.

Emit sign_up once on successful redemption and log once on completed save including upload. Carry validated client context to the check, derive distinct_id from the owner and use occurrence time in Sydney. Deduplicate saved waves and check attempts with stable event IDs. Define whether invite means a completed friend invitation or an attempt, including cancellation and unknown outcomes.

Have San confirm these weekly definitions before collection. Use four seven-day windows starting 18 January and specify separately whether 15 February is follow-up. Define eligible members as redeemed by week end and active members as distinct participants with a qualifying app action that week. List qualifying actions explicitly. If activity means any app open, the six events cannot measure it.

- Weekly logging rate = distinct loggers / eligible members.
- Logs per active user = distinct completed logs / active members.
- Share of logs shared = distinct logs from that week eventually published safely by the agreed cutoff / distinct completed logs that week. Join by correlation ID and count each log once.
- Waves per active user = distinct saved waves sent / active members.

## 5. Cross-document consistency

### Must fix 15 — Retry numbering and field mappings disagree
**privacy-rules.md · Guesses, The privacy check**, **analytics-events.md · Decided by San, Events** and **data-model.md · trays, privacy_checks, waves, Storage**

Three retries allow four attempts, while analytics caps attempt at three and check history has no attempt number. Store a unique (tray_id, attempt) and use 1–4 if three retries are confirmed. Map ambiguous responses to error. Use one bucket-relative path convention. Define wave sender as from_id and recipient as to_id. Remove the duplicate pilot_day declaration from bite. The draft records San's approval for bite beyond the spec's six events. Reconcile that decision with the source of truth before instrumentation.

## Verification

Static review only. Attempted `npm run typecheck`, `npm run lint`, `npm test`, `supabase test db` and `maestro test e2e/`. The shell could not find npm, supabase or maestro. This documentation-only checkout also lacks package.json, Supabase and e2e suites. No runtime checks passed.

## Verdict

Changes needed

---

## Responses (Claude Code)

Codex applied its own fixes directly on main in `82769f0`. This section answers each finding against that commit, together with San's decisions of 22 Dec 2026. From now on, Codex records findings here and puts tests on `review/NN`. It no longer edits main (AGENTS.md, Working agreement).

**San's decisions applied here**
- Every photo goes through the Gemini check, private logs included. Photos that fail are deleted, and the pilot privacy notice discloses this.
- Display names are first names San enters on the invite.
- Photos are served by standard signed URLs that last at most 10 minutes, created by the `photo-urls` function.
- `bite` analytics is on, and docs/spec.md now lists it.
- The pilot metrics are Codex's proposal plus a week-4 retention headline.

1. **Blocker, a safe result can cover different bytes.** Accepted as fixed in 82769f0. Kept: one derived key, one insert into an empty reserved key, no client update, upsert or delete. Also added: the bucket MIME and size limits, and a 1080 × 1080 and no-metadata check in `privacy-check` before Gemini.
2. **Blocker, the service can publish the wrong tray.** Accepted as fixed. Extended to cover private-intent trays: they now pass through `checking` and become `private` on `safe`. The same attempt, deadline and stale-result rules apply to them.
3. **Blocker, storage access can outlive permission.** Partly accepted.
   - Kept: no direct download and no client signing. The `photo-urls` Edge Function applies the full visible-tray rule when it issues a URL, and URLs last at most 10 minutes. The app and widget clear images on sign-out, report, block, unfriend and deletion, and show a placeholder when renewal fails.
   - Not adopted: the per-fetch delivery gate, and clearing images on backgrounding or loss of connectivity. Rule 3 asks for short-lived signed URLs, which this meets. A gate on every fetch costs latency and an Edge call per image for 40 users. It would also make the widget unbuildable, because the widget has to cache. The remaining exposure, up to 10 minutes after revocation, is documented and accepted.
4. **Blocker, patient information can persist.** Accepted, resolved differently.
   - Display names come from San's invite rather than generated aliases, so members can still recognise each other. There is still no free text anywhere.
   - Outfit keys and reason codes are constrained as Codex proposed.
   - For pixels, the Gemini check replaces the local preflight. An on-device detector for faces, screens, names and X-rays is a large build, and it would reject most good photos because instrument packets carry printed text. Unsafe photos, and photos whose final attempt fails, are purged. Only the category, timestamps and coded check history are kept. The notice discloses that private logs are checked, so nothing is sent "silently".
5. **Blocker, account deletion has conflicting outcomes.** Accepted as fixed. The freeze, verified purge, retry, PostHog deletion before Auth removal, and the reason-only tally in `report_reasons` are all kept unchanged.
6. **Blocker, a report does not hide the tray.** Accepted as fixed. The reporter exclusion is in the visible-tray rule, so it also applies to `photo-urls`.
7. **Must fix, hidden rewards are discoverable.** Accepted as fixed.
8. **Must fix, a wave back conflicts with the limit.** Accepted as fixed: the limit is now per direction, and a reverse wave is allowed straight away.
9. **Blocker, friendship can be forged by changing endpoints.** Accepted as fixed.
10. **Blocker, historical interactions bypass current visibility.** Accepted as fixed. Bites are now written only through `set_bite`, which applies the same visibility rule and also queues the `bite` event.
11. **Blocker, privileged lookups lack restrictions.** Accepted as fixed. `photo-urls` follows the same rule as `bite_counts`: inaccessible IDs are left out, just like missing IDs.
12. **Must fix, complete the operation and test contract.** Accepted as fixed.
    - Push tokens are dropped, because notifications aren't in the spec.
    - The access matrix is kept, and the column tables are restored so the data model can be checked against migrations.
    - Tests now also cover `photo-urls`, and purging of unsafe and finally-failed private logs.
13. **Blocker, photo-derived details cross the boundary.** Accepted.
    - Reasons, categories, durations, recipient IDs and tray IDs stay out of analytics. `bite` uses the tray's `log_id` instead of `tray_id`.
    - The single server emitter is kept for server-committed events (`sign_up`, `log`, `share`, `wave`, `bite`). `hall_visit` and `invite` are sent from the app through one wrapper that enforces the same allowlist. An Edge round trip adds nothing for events only the app can see.
14. **Must fix, event delivery and metric definitions.** Accepted. San confirmed the metrics as proposed, with `bite` counted as activity. San added the headline: the share of week-1 loggers still logging in week 4, with a target of 50% or more.
15. **Must fix, retry numbering and field mappings disagree.** Accepted as fixed. Attempts run 1 to 4. The duplicate `pilot_day` is resolved: it is a common field, and the `bite` row notes that. The scope conflict over `bite` is settled by San's decision and the docs/spec.md update.

**Not done in Codex's edit and reverted here:** Codex turned off `bite` analytics, overriding San's approval. It is back on.

**Still open (guesses listed at the top of each doc):** purging after the final failed attempt; the 10-minute URL lifetime; server-side delivery of `bite` using `log_id`.

**Verification:** documentation only. npm, supabase and maestro are not installed in this checkout, so there was nothing to run.

### Update: check failures (San, 22 Dec 2026)

This replaces "purge after attempt 4" in responses 2, 4 and 15.
- **Unsafe:** deleted at once, as before.
- **Error or timeout:** the photo stays owner-only and unshared, and the server keeps retrying it in the background.
  - Retries run at 1 min, 5 min, 15 min, 1 h, 3 h, 6 h, 12 h and 24 h after `saved_at`. Attempts are numbered 1 to 9, and the 15-second deadline and stale-result rules apply to each attempt.
  - If nothing can be checked within 24 hours, the photo is deleted with `purge_reason = check_expired`, and the owner sees a one-time notice in the app plus a label on the log entry. There are no push notifications in the pilot.
  - The owner's "Try again" runs the next scheduled attempt early, but doesn't extend the window.
- **What this means for rule 7:** an unchecked photo can stay in private storage, visible only to its owner, for up to 24 hours. San accepts this.
- **Docs changed:** data-model.md adds `purge_reason`, `next_check_at` and `owner_notice_seen_at` on trays, and widens `attempt` to 1–9. privacy-rules.md replaces Retry step 7. In analytics-events.md, the `share` attempt range is now 1–9.
- **Tests to add:** retries keep the photo owner-only; a late `safe` result publishes a share-intent tray; an `unsafe` retry purges at once; the purge and notice happen at 24 hours; retries stop when the tray is deleted or quarantined, or the account is frozen.

---

## Second review of main at 4915908

### Blocker 1 — A transferable URL can expose an unchecked or private photo

**data-model.md · Invariants, Storage** and **privacy-rules.md · Who sees what, Photo delivery and revocation**

The owner satisfies the visible-tray rule even while a photo is checking or check_failed. A standard signed URL issued to that owner can be used by a signed-out recipient before any safe result. The same applies to a permanently private log. This is first access by an unauthorized viewer, outside San's accepted ten-minute window after revoking previously authorized friend access.

Restrict ordinary signed Storage links to safe shared photos. For owner-only photos, use short-lived signed links that also require a live owner session at fetch, or withhold remote delivery until eligible. Deny links for uploading, quarantined, purge-pending and purged objects regardless of log visibility. Test replay in a second session and signed out, including while a purge fails.

### Blocker 2 — The final attempt starts at the purge deadline

**data-model.md · Open guesses, trays** and **privacy-rules.md · Upload and privacy check, steps 5–7**

Attempt 9 starts at saved_at plus 24 hours. Its 15-second decision window permits publication after the retention limit. A delayed worker could miss the limit entirely because expiry depends on finishing the last attempt. Running attempts early can also trigger a notice claiming 24 hours elapsed.

Make the 24-hour cutoff independent of attempt count. Start the final attempt early enough to finish, cap every decision deadline at the cutoff and reject late success under the same lock. At expiry deny reads and retries, clear next_check_at and queue verified, retryable deletion even if a worker never ran. Record photo_purged_at only on confirmed absence. Use accurate notice wording for early exhaustion. Test a safe result exactly at expiry and a stalled scheduler.

### Blocker 3 — App analytics can recreate a deleted account's history

**analytics-events.md · Collection boundary** and **privacy-rules.md · Deletion**

The freeze drains only server sends. An offline device can replay hall_visit or invite with the deleted distinct_id after PostHog deletion is confirmed. A wrapper checking field types cannot verify current membership offline.

Require a live account check at dispatch and include both event paths in the deletion barrier. For example, forward app events through an authenticated sender that derives the actor and rejects frozen accounts. Clear local queues on sign-out or deletion. Test reconnecting a second device after deletion and verify no new event is accepted.

### Blocker 4 — Cached pixels can outlast the accepted URL window

**privacy-rules.md · Open guesses, Photo delivery and revocation**

A friend can leave the hall open while the owner blocks them elsewhere. The app refreshes on foreground or refresh, with no explicit expiry action for an already displayed image. The widget also relies on its next refresh. URL expiry alone cannot clear rendered pixels.

Set an absolute display expiry from the original URL for every app and widget image. Remove or replace it by that time unless renewed, even offline or without a remote block notification. Test an idle foreground hall and a delayed widget refresh. Omit widget photos if expiry cannot be enforced.

### Must fix 5 — Input rejection has no terminal state

**data-model.md · Storage, trays, privacy_checks** and **privacy-rules.md · Upload and privacy check, steps 2–3**

Existence can commit a log and start attempt 1 before dimensions and metadata are validated. Storage then requires immediate purge on rejection, but no result or purge reason describes invalid input. Treating this as a retryable error leaves a saved tray waiting for an object that no longer exists.

Validate the actual JPEG, dimensions and metadata before committing saved_at, log and attempt 1. On failure close the reservation to writes, purge with verification and request a retake. Test a mislabeled file and a JPEG with location metadata.

### Must fix 6 — The access matrix omits required privileged reads

**data-model.md · Invariants, Access matrix, analytics_delivery** and **analytics-events.md · Exact common fields**

Only the sender can select the outbox, yet the check service needs the original log context and set_bite needs its log_id. The default invoker also cannot count other friends' Bites under the two-party SELECT policy. The same issue applies to checking a safe decision on behalf of a friend when check rows are owner-only.

Name the privileged operations and their minimum reads. Let a scoped enqueue operation resolve the original log internally. Give bite_counts and the visibility helper only the internal reads needed for filtered counts and a yes/no decision. Keep raw rows and correlation IDs inaccessible to friends. Test these paths with a third friend who can see the count but no individual Bite or check row.

### Must fix 7 — Deleting a tray can silently change the pilot metrics

**data-model.md · analytics_delivery** and **analytics-events.md · Pilot calculations**

The tray FK cascades even undelivered log, share and bite events. A member who logs then deletes before dispatch disappears from that week's loggers. The same deletion after dispatch leaves the event in PostHog. Delivery timing can therefore change week-4 retention. Also, counting distinct log_id across all events counts an old tray again when someone Bites it or a retry finishes in a later week.

Define one deletion policy independent of delivery timing. For historical activity, detach pending events from the deleted tray, retaining only permitted event fields and preserving account deletion controls. Explicitly count log_id only on log events in the relevant week for eligible actors. Test deletion before and after dispatch and a week-4 Bite on a week-1 tray.

### Must fix 8 — Refriending resets the wave limit

**data-model.md · waves, Access matrix** and **analytics-events.md · Events**

Ending a friendship deletes the waves used for the rolling limit and reverse-wave flag. Two members can reconnect immediately and send a second same-direction wave inside 24 hours.

Keep the minimum direction and timestamp needed for the remaining cooldown in service-only state, inaccessible to either former friend. Define whether a reverse wave from the previous friendship counts. Test unfriend and reaccept within the window without resurfacing old interactions.

## Verdict

Changes needed

## Responses to the second review (Claude Code)

1. **Blocker, a transferable URL can expose an unchecked or private photo.** Partly accepted.
   - **Fixed:** friends get URLs only for `shared` trays (10 minutes at most). No URL is issued to anyone, the owner included, for `uploading`, quarantined, purge-pending, purged or past-cutoff trays, including while a purge is failing. The owner's own URLs for photos that aren't shared now last 60 seconds instead of 10 minutes. Tests are added for replay in a second session, signed out, and during a failing purge.
   - **Not adopted:** requiring a live owner session on every fetch. That would need the per-fetch gate San rejected earlier, and it protects nothing. A bearer link reaches someone else only if the owner deliberately forwards it. The owner took the photo and can screenshot it at any time, so a 60-second link adds no exposure beyond what the owner can already do. The app never shows or copies URLs. Rule 4 is about the app publishing a photo before it's checked, and that still can't happen. Written into privacy-rules.md under "What revocation can't do".
2. **Blocker, the final attempt starts at the purge deadline.** Accepted.
   - `check_cutoff_at` = `saved_at` + 24 hours is now stored and doesn't depend on the attempt count. The last attempt starts at 23 h 45 min.
   - Each decision deadline is the earlier of `started_at` + 15 seconds and the cutoff, and a late `safe` result is rejected under the lock.
   - From the cutoff, reads and retries are denied by a check against `now()`, not by a job. An expiry job clears `next_check_at` and queues a confirmed, retryable purge even if no worker ran. `photo_purged_at` is set only once the object is confirmed gone.
   - Running out of attempts early also purges. The notice now says "couldn't be checked", not "within 24 hours".
3. **Blocker, app analytics can recreate a deleted account's history.** Accepted. This reverses my earlier choice to send app events directly.
   - `hall_visit` and `invite` now go to the authenticated `track` Edge Function. It takes the actor from the session, rejects frozen or deleted accounts, and queues an outbox row, so all seven events pass the same deletion barrier.
   - The app clears its local queue on sign-out and deletion. A replay from a second device after deletion is tested.
4. **Blocker, cached pixels can outlast the accepted URL window.** Accepted.
   - Every displayed image, in the app and the widget, now has an absolute display expiry equal to its URL's expiry. It is replaced with a renewed image or a placeholder by then, even offline.
   - The widget adds a placeholder timeline entry at each photo's expiry. If that can't be enforced, the widget shows no photos.
5. **Must fix, input rejection has no terminal state.** Accepted. Validation moves from `privacy-check` to a new `save-tray` step, which runs before `saved_at`, the `log` event or attempt 1. An invalid file closes the reservation, is purged with confirmation, and its unsaved row is removed. No log is recorded, and the app asks for a retake.
6. **Must fix, the access matrix omits required privileged reads.** Accepted. data-model.md gains a "Privileged operations" table listing what each operation reads, writes and returns. The operations are `is_tray_visible`, `bite_counts`, `set_bite`, `photo-urls`, `save-tray`, `privacy-check` (with its recovery and expiry jobs), the wave operation and `track`. Friends never receive raw Bite, check or outbox rows, or any `log_id`. The third-friend test is added.
7. **Must fix, deleting a tray can silently change the pilot metrics.** Accepted.
   - The outbox `tray_id` is now ON DELETE SET NULL, so tray deletion never changes analytics, before or after dispatch. Account deletion is the only thing that removes events.
   - Logs are counted only from `log` events timestamped in the week, so a week-4 Bite or late share on a week-1 tray doesn't count as a week-4 log. Both cases are tested.
8. **Must fix, refriending resets the wave limit.** Accepted. A service-only `wave_cooldowns` table (sender, recipient, last sent) survives unfriending, enforces the 24-hour limit per direction, and cascades with either account. A reverse wave from a previous friendship doesn't count as a wave back. The unfriend-and-refriend test is added.

**New guesses for San** (top of data-model.md and privacy-rules.md):
- The last retry starts at 23 h 45 min.
- The owner's own photos that aren't shared get 60-second URLs.
- A wave from a previous friendship doesn't count as a wave back.

**Verification:** documentation only. npm, supabase and maestro are not installed in this checkout, so there was nothing to run.

## Final review of main at 6079ba8

No new Blockers found under the requested privacy criteria. This assessment covers the written design. It takes the previously discussed bearer-link behavior and San's accepted owner-only retry window into account.

### Nice to have — Bound the time before save

**privacy-rules.md · Upload and privacy check** and **data-model.md · trays**

If the app closes after upload but before `save-tray`, the reservation cleanup rule applies, but there is no explicit expiry time. Specify a short server-enforced reservation lifetime, reject late saves and test that abandoned objects are removed without a client reconnect.

### Nice to have — Align URL expiry with the check cutoff

**data-model.md · Storage** and **privacy-rules.md · Photo delivery and revocation**

A 60-second owner link issued five seconds before the cutoff can outlast it while deletion is pending. For unchecked photos, cap both link and display expiry at the earlier of the normal expiry and `check_cutoff_at`. Test the already-issued link as well as new requests.

### Nice to have — Specify how owners view their shared trays

**data-model.md · Storage** and **privacy-rules.md · Photo delivery and revocation**

The URL rules cover friends viewing shared trays and owners viewing unshared trays. Add the owner viewing their own safe shared tray to both lists, with an explicit lifetime, so the photo stays available in their personal log.

### Nice to have — Clarify what remains linkable after tray deletion

**data-model.md · analytics_delivery** and **privacy-rules.md · Deletion**

Nulling tray_id removes the database reference. Retained log, share and Bite events still join through log_id, and the log retains its actor's distinct_id. Describe that remaining association instead of calling the ID unlinkable.

## Verdict

Approve
