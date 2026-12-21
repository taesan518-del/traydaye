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
