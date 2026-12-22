# Pilot data model

## Open guesses
1. Background retry schedule after an `error` or `timeout`: attempts start at 1 min, 5 min, 15 min, 1 h, 3 h, 6 h, 12 h and 23 h 45 min after `saved_at`, so 9 attempts at most. The hard cutoff is `check_cutoff_at` = `saved_at` + 24 hours, whatever the attempt count. The owner's "Try again" runs the next scheduled attempt early, but doesn't add attempts or move the cutoff.
2. Signed photo URLs last at most 10 minutes for a friend's shared photo, and 60 seconds for the owner's own photo that isn't shared.
3. A display name is the first name San enters on the member's invite. From open sign-up, the member types it when joining. Nobody can change it in the app either way.
4. The owner is told about a purge in the app (a one-time notice and a label on the log entry), not by push notification, since the pilot has no push notifications.
5. A reverse wave sent before the current friendship was accepted doesn't make a new wave a "wave back".

## Status: invites now, open sign-up later
San decided on 23 Dec 2026 that the pilot has open sign-up. It is a later slice, after the privacy check and before launch (docs/spec.md, "Open sign-up").
- **What runs today:** single-use invites. `cohort_invites`, the private service tables and "Account and invite locking" describe the current code.
- **What replaces it:** the "Open sign-up (later slice)" section. Where the two differ, that section applies once its slice is merged, and that slice updates the rest of this file.

## Invariants

This is a design contract for Supabase in Sydney.
- Every timestamp is a server-generated UTC `timestamptz`. IDs are UUIDs. New entities get fresh server IDs, and IDs are never reused.
- Fields are required unless marked nullable. PK means primary key and FK means foreign key.
- User references point to `auth.users` with ON DELETE CASCADE, including both ends of social relationships. Other references restrict deletion unless stated otherwise.
- Catalog rows do not change during the pilot.

Access:
- RLS is on for every table. Anonymous callers have no privileges, and every operation not listed is denied to everyone.
- A member is an authenticated, live pilot account whose profile is not being deleted. Live membership is checked even when the JWT has not expired.
- "Self" is always `auth.uid()`, never a value from the request body.
- Service credentials exist only in Edge Function secrets. San uses restricted dashboard operations for manual grants and moderation. Privileged operations still need explicit authorization even though they bypass RLS.

Definitions:
- **Friend** means two live members with an accepted friendship and no block in either direction. A former friend, or someone with a pending request, is a stranger unless a rule says otherwise.
- **Visible tray** means a live row owned by self, or a live friend's `shared` row with a `safe` decision for its object. Trays the viewer has reported are excluded in both cases. The same rule applies to every feed, hall, widget, count and photo-URL request. Rows being deleted are never visible. The owner can still delete, and cleanup can still run, on rows that are hidden.

Functions:
- Functions run as invoker unless marked privileged.
- Relationship and visibility helpers stay private: public execution is revoked, the search path is fixed, and objects in any definer function are schema-qualified.
- Only the named caller-scoped operations are exposed, and only to their intended roles.
- A target that exists but can't be accessed returns the same "absent" result as a missing one. Authorization is checked before any FK or uniqueness error could reveal a hidden ID.

Concurrency and updates:
- Changes to a pair of users are serialized on the unordered pair, and changes to a tray on the tray. Affected accounts are locked in a stable order before writes.
- Both the old and the resulting row are checked, including RLS USING and WITH CHECK where they apply.
- Only the fields named for update can change. Entity IDs, keys, timestamps and derived fields can't be changed by clients. Unrestricted INSERT or UPDATE is never granted on a row that has privileged fields.

## Tables

### profiles
| column | type | notes |
|---|---|---|
| id | uuid PK | = auth.users.id |
| display_name | text | copied from the invite at redemption (from open sign-up, typed by the member once when joining); clients cannot change it afterwards |
| friend_code | text unique | random, 8 characters; readable by its owner only; carried by the "add me" link |
| outfit | jsonb | map from a subset of `head`, `face`, `body` to owned outfit_items IDs in the matching slot; extra keys, nested values and unknown items are rejected |
| deleting_at | timestamptz null | set by the deletion service |

### cohort_invites
Current code only. Removed by the open sign-up slice.

| column | type | notes |
|---|---|---|
| code | text PK | random single-use secret issued by San; never reissued |
| display_name | text | the member's first name, 1 to 30 letters, entered by San |
| expires_at | timestamptz | |
| used_by | uuid null | starts null |
| used_at | timestamptz null | starts null |

Redemption:
- Public sign-up is off. Only `redeem-invite` can create an account, and only after the email address is verified by a one-time code.
- It locks and reserves one unused, unexpired invite.
- In one transaction it consumes the invite and creates the profile, the starter items and the founding sunglasses. Creating the Auth user is idempotent, and incomplete accounts are cleaned up.
- No session can reach pilot data before that transaction completes. The email address stays in Auth.
- A used invite row is deleted along with its account.

### friendships
| column | type | notes |
|---|---|---|
| requester_id | uuid | composite PK with addressee_id |
| addressee_id | uuid | the two IDs must differ; each pair is unique regardless of direction |
| status | enum `pending`, `accepted` | |
| created_at | timestamptz | |
| responded_at | timestamptz null | set only on acceptance |

Requests:
- Friend-code lookups and requests are exact-match only and rate-limited. There is no search or listing.
- `lookup_friend_code` returns only `id`, `display_name` and the equipped-outfit rendering data, and only to an unblocked member.
- A request looks the code up again and records the caller as requester.
- Only the original addressee can accept a pending request, and neither ID can change. Blocks are checked again under the pair lock.
- An "add me" link carries the owner's friend code. Whoever opens it is the requester, and the link's owner is the addressee, so the owner always accepts. Opening a link alone creates nothing.
- The addressee of a pending request sees the requester's `id`, `display_name` and equipped outfit, so they can decide, report or block. The requester sees no more than the lookup already showed. Neither sees trays.
- Declining deletes the request without telling the requester.
- No friendship is created automatically. The one exception to a separate acceptance is the welcome offer below, where San has agreed in advance.

### blocks
| column | type | notes |
|---|---|---|
| blocker_id | uuid | composite PK with blocked_id; the two IDs must differ |
| blocked_id | uuid | |
| created_at | timestamptz | |

A block deletes any pending or accepted friendship in the same transaction. Unblocking never restores the friendship.

### trays
| column | type | notes |
|---|---|---|
| id | uuid PK | |
| owner_id | uuid | |
| procedure_category | enum | `exam_hygiene`, `restorative`, `endodontic`, `extraction_surgical`, `prosthodontic`, `other` |
| intent | enum `private`, `share` | fixed at capture |
| status | enum | `uploading`, `checking`, `private`, `shared`, `blocked`, `check_failed`, `deleting` |
| created_at | timestamptz | |
| saved_at | timestamptz null | set once by `save-tray`, after the file is validated |
| check_cutoff_at | timestamptz null | `saved_at` + 24 hours, set with `saved_at` |
| shared_at | timestamptz null | only `shared` rows have it; cleared on quarantine or deletion |
| photo_purged_at | timestamptz null | set only after the object's absence is confirmed; the log is kept |
| purge_reason | enum null | `unsafe`, `check_expired`, `patient_info_report`; set with `photo_purged_at` |
| next_check_at | timestamptz null | when the background retry runs next; set only while `check_failed` and before `check_cutoff_at`; cleared at the cutoff |
| owner_notice_seen_at | timestamptz null | set once by the owner after seeing the purge notice |

Every photo is checked, whatever its intent:
1. A new tray starts as `uploading`. The `save-tray` function then validates the stored object: it must be a real JPEG, 1080 × 1080, with no metadata.
   - If the file is valid, one transaction sets `saved_at` and `check_cutoff_at`, moves the tray to `checking` with attempt 1, and queues the `log` event.
   - If the file is invalid, the reservation is closed to writes, the object is purged and its absence confirmed, and the unsaved row is removed. No log or event is recorded, and the app asks for a retake.
2. A `safe` result makes it `private` (private intent) or `shared` (share intent).
3. An `unsafe` result makes it `blocked` and purges the object.
4. An `error` or `timeout` result makes it `check_failed`. The photo stays owner-only and unshared, and the server retries it in the background on the schedule above. A later `safe` or `unsafe` result applies as in steps 2 and 3.
5. **Cutoff.** `check_cutoff_at` holds no matter how many attempts have run or whether a worker ran at all.
   - Each attempt's decision deadline is the earlier of `started_at` + 15 seconds and `check_cutoff_at`. A `safe` result at or after the cutoff is rejected under the same lock.
   - From the cutoff, a tray without a `safe` result is denied to `photo-urls` and to retries by rule, because the check compares against `now()` and doesn't wait for a job.
   - An expiry job clears `next_check_at` and queues a confirmed, retryable purge with `purge_reason` = `check_expired`.
   - If all 9 attempts fail before the cutoff (because the owner used "Try again"), the same purge runs straight away.
   - The owner is notified in the app.
6. Retries stop if the tray is being deleted, quarantined or its account frozen.

The status can never be set by writing it directly. There is no caption and no client-supplied path. Category totals count the owner's saved logs by `saved_at`, including blocked, failed and purged ones.

### privacy_checks
| column | type | notes |
|---|---|---|
| tray_id | uuid FK trays, cascade | composite PK with attempt |
| attempt | smallint 1 to 9 | |
| started_at | timestamptz | |
| result | enum null | `safe`, `unsafe`, `error`, `timeout`; null while pending, set once |
| reasons | enum[] | `face`, `screen`, `name`, `xray`, `patient_document`; empty unless `unsafe` |
| model | enum | approved Gemini model IDs |
| duration_ms | int null | nonnegative, set once |

No text from the model is stored. An attempt's decision deadline is the earlier of `started_at` + 15 seconds and the tray's `check_cutoff_at`.

### bites
| column | type | notes |
|---|---|---|
| tray_id | uuid FK trays, cascade | composite PK with user_id |
| user_id | uuid | |
| created_at | timestamptz | |

Each friend can give one Bite per tray and can undo it. You can't Bite your own tray. Bites are added and removed only through `set_bite(tray_id, on)`, which also queues the `bite` event.

### waves
| column | type | notes |
|---|---|---|
| id | uuid PK | |
| from_id | uuid | sender |
| to_id | uuid | recipient, different from from_id |
| created_at | timestamptz | |

Each direction allows one wave per rolling 24 hours, checked under the pair lock against `wave_cooldowns`. A reverse wave is allowed straight away. Waves are never generated by the system.

### wave_cooldowns
| column | type | notes |
|---|---|---|
| from_id | uuid | composite PK with to_id |
| to_id | uuid | |
| last_sent_at | timestamptz | |

This table is service-only, and neither member can read it. It isn't cleared when a friendship ends, so unfriending and refriending can't reset the 24-hour limit. Rows cascade with either account. `is_wave_back` is true only if the reverse `last_sent_at` is within 24 hours and after the current friendship's `responded_at`.

### hall_seen
| column | type | notes |
|---|---|---|
| viewer_id | uuid | composite PK with tray_id |
| tray_id | uuid FK trays, cascade | |
| seen_at | timestamptz | |

The hall shows each friend's latest visible shared tray, ordered by `shared_at` and then `id`, descending. A tray is "new" until the viewer has seen it.

### reports
| column | type | notes |
|---|---|---|
| id | uuid PK | |
| reporter_id | uuid | always the caller |
| tray_id | uuid null FK trays, SET NULL | |
| reported_user_id | uuid | for a tray report, taken from the tray |
| reason | enum | `patient_info`, `inappropriate`, `harassment`, `other`; no notes |
| status | enum `open`, `actioned`, `dismissed` | always starts as `open` |
| created_at | timestamptz | |

A reported tray stays hidden from the reporter for as long as the tray exists, whatever the report's status.

### report_reasons
| column | type | notes |
|---|---|---|
| reason | enum PK | same values as reports.reason |
| total | int | nonnegative |

A service-only tally of reports made against accounts that have since been deleted. It holds no IDs and no times.

### outfit_items
| column | type | notes |
|---|---|---|
| id | uuid PK | |
| slot | enum `head`, `face`, `body` | |
| asset_key | enum | bundled art |
| source | enum `starter`, `founding`, `achievement` | |

There is no public catalog of reward names.

### user_outfit_items
| column | type | notes |
|---|---|---|
| user_id | uuid | composite PK with item_id |
| item_id | uuid FK outfit_items | |
| unlocked_at | timestamptz | |

### achievements
| column | type | notes |
|---|---|---|
| id | uuid PK | |
| name | text | from a fixed catalog |
| description | text | from a fixed catalog |
| outfit_item_id | uuid unique FK outfit_items | must be an `achievement` item |

### user_achievements
| column | type | notes |
|---|---|---|
| user_id | uuid | composite PK with achievement_id |
| achievement_id | uuid FK achievements | |
| awarded_at | timestamptz | |

San awards achievements by hand, and the linked item is granted in the same transaction. Nothing is awarded automatically. Other members' avatars are drawn from the profile rendering data, which holds only the equipped slot and art key. The bundled art can't hide that an asset exists, so achievement names, criteria and item mappings stay on the server until earned.

### analytics_delivery
This outbox holds all seven events. `sign_up`, `log`, `share`, `wave` and `bite` are queued by the server action. `hall_visit` and `invite` are queued by the authenticated `track` function (see analytics-events.md).

| column | type | notes |
|---|---|---|
| event_id | uuid PK | random; sent as `$insert_id` |
| actor_id | uuid | |
| tray_id | uuid null FK trays, SET NULL | `log`, `share` and `bite` only; set to null when the tray is deleted |
| event | enum | `sign_up`, `log`, `share`, `wave`, `bite`, `hall_visit`, `invite` |
| occurred_at | timestamptz | |
| app_version | enum | approved builds |
| platform | enum `ios`, `android` | |
| log_id | uuid null | random correlation ID, `log`, `share` and `bite` only |
| attempt | smallint null | `share` only |
| intent | enum null | `log` only |
| result | enum null | `share` only |
| is_wave_back | boolean null | `wave` only |
| action | enum `added`, `removed` null | `bite` only |
| friends_shown | int null | `hall_visit` only |
| new_count | int null | `hall_visit` only |
| method | enum null | `invite` only |
| outcome | enum null | `invite` only |
| delivered_at | timestamptz null | |

A check constraint requires exactly the fields for each event. There is no free-form JSON.

Delivery rules:
- A row is queued in the same transaction as the action.
- The `log` row is the source of the `log_id` and the original build details used by later `share` events. There is one `sign_up` per actor and one `share` per tray and attempt.
- Only the event fields are sent, never the whole row.
- Delivered rows are kept until collection ends or the account is deleted, so retries can be suppressed.
- **Tray deletion** doesn't change analytics, whether the event has been delivered or not. Pending events still send, with `tray_id` set to null. They carry only `log_id`, which can't be linked to anything once the tray is gone.
- **Account deletion** is the only thing that removes events: pending rows are cancelled and PostHog events are deleted.
- Sending stops when an account is frozen, and in-flight sends finish before the PostHog deletion.

### Private service tables
These five tables support sign-up and account deletion. San approved listing them here on 22 Dec 2026.
- **The app can't read or write them.** They are in the `private` schema, which the API doesn't expose. RLS is on with no policies, and `anon`, `authenticated` and `service_role` have no privileges on them. Only the database's own checked functions, triggers and cleanup jobs use them.
- None of them holds a name, an email address or a raw IP address. `email_hash` isn't secret from someone who already knows the address, so its rows are short-lived.
- Cleanup jobs run every 15 minutes, so a row can outlast the limits below by up to about 15 minutes.

#### invite_failures
Counts failed invite guesses, for the limit of 30 per network address per 15 minutes.

| column | type | notes |
|---|---|---|
| client_key | text | keyed hash (HMAC-SHA256) of the caller's IP address; not unique |
| failed_at | timestamptz | |

- A row is added for a code that was never issued, and when a pending sign-up switches to a different email.
- **Kept:** 15 minutes, then deleted by the client's next check or the purge job.

#### issued_invite_codes
Remembers which codes were ever issued, so a used, expired, revoked or deleted code never counts as a guess and is never issued again.

| column | type | notes |
|---|---|---|
| code_hash | bytea PK | SHA-256 hash of the code; no link to a person, account or time |

- **Kept:** indefinitely. It survives account deletion and invite revocation on purpose, and no job removes it.

#### account_deletions
Records that an account's deletion has started, even if it has no profile yet, so it can't join or see a name while deletion finishes.

| column | type | notes |
|---|---|---|
| user_id | uuid PK FK auth.users, CASCADE | |
| requested_at | timestamptz | first request; repeats don't change it |

- **Kept:** until the Auth user is removed, normally within the same request. If that removal fails, the cleanup job removes the user, and this row with it, once the request is an hour old.

#### pending_signups
Links an invite to the one email address currently signing up with it, so an invite can't hold more than one unverified account. It is written before Auth is contacted.

| column | type | notes |
|---|---|---|
| code | text PK FK cohort_invites, CASCADE | the invite code |
| email_hash | bytea unique | SHA-256 hash of the address |
| reserved_at | timestamptz | when this sign-up last started |

- **Kept:** until the person joins or starts deletion, the address is corrected or moves to another invite, or the invite is removed. Otherwise the cleanup job removes it after an hour, once its unverified account is gone.

#### code_sends
Reserves each invite email before Auth is asked to send it, so an address gets at most one a minute, even from overlapping requests.

| column | type | notes |
|---|---|---|
| email_hash | bytea PK | SHA-256 hash of the address |
| send_id | uuid | identifies the attempt, so only that attempt can release it after a failed send |
| reserved_at | timestamptz | |

- **Kept:** one minute, then deleted by the cleanup job. A send that Auth reports as failed is deleted at once.

### Account and invite locking
Current code only. Open sign-up keeps the three-step rule and replaces the invite rows of the table.

Preview, joining, deletion, cleanup and sending a code can overlap for the same account or invite. They all follow one rule:
1. Take one database-wide lock (`private.lock_accounts`) until the step commits, so our own steps run one at a time. Nobody waits on Auth or email while holding it.
2. Lock the account's `auth.users` row. Supabase Auth can't take the first lock, but it locks this row whenever it verifies, signs in or removes a user.
3. Only then read the current state and decide.

What happens in each overlap:

| Steps | If the first one wins | If the second one wins |
|---|---|---|
| preview, deletion or removal | the name was shown to a live account | no name |
| preview, join | preview shows the name, then the join completes | preview answers `already_member` |
| join, deletion | the new profile is frozen and its `sign_up` cancelled | the join is refused and the invite stays unused |
| join, cleanup | the account, profile, invite and event are kept | the join is refused and the invite stays unused |
| join, sending a code | the invite is used; a code still being sent is void and its unverified account is removed | the join uses the invite and the pending sign-up is cleared |
| join, another join on the same invite | the first joins, the second is refused | the reverse |
| deletion, cleanup | the frozen account is kept for an hour for the app to finish | nothing is left to delete |
| sending a code, cleanup | the account counts as active for another hour | Auth creates a fresh account and sends the code |
| sending, sending to the same address | one email; the second start is told a code was just sent | the reverse |
| sending, sending to a corrected address | the correction takes over at once and the mistyped, unverified account is removed, even if its email was still being sent | the reverse |
| entering a code, correcting the address | the verified account is kept | the mistyped account is removed and its code stops working |
| San revoking an invite, any of these | the invite is refused | a joined member's invite can't be revoked this way |

- Cleanup removes people who haven't joined an hour after their last sign-up step: created, sent a code or signed in. It never removes a joined account unless its owner asked for deletion and that stalled for an hour.
- One lock for everyone was chosen for 20 to 40 people. The pilot can now reach 100, so the open sign-up slice must measure waits at that size, and split the lock per account if they are noticeable.

## Open sign-up (later slice)
Not built yet. This is the contract for that slice.

**Joining**
- One email step serves new and returning members. Only our Edge Function creates accounts, and Supabase Auth's public sign-up stays off.
- An account starts unverified. Entering the emailed code verifies it. No session can reach pilot data until the join finishes.
- The join takes the account lock, checks again that the account is live, verified and not a member, that sign-up is on and that there are fewer than 100 profiles. Then, in one transaction, it creates the profile with the typed name, the starter items, the founding sunglasses and the `sign_up` event.
- `display_name` is 1 to 30 letters, checked by the database. It is written once. San can correct it by hand.
- When sign-up is full or switched off, no new account is created and no name is stored. Existing members can still sign in.
- The email step answers the same way for every address. It must not reveal whether an account exists, including when sign-up is full.

**Welcome offer**
- San's account ID is a server-side setting. The app never sends it.
- `profiles` gains `welcome_answered_at` (timestamptz null), set once by `answer_welcome(accept)`, whichever answer is given. A second call changes nothing.
- The offer shows San's `display_name` and equipped outfit only.
- Yes creates one `accepted` friendship under the pair lock, with the new member as requester and San as addressee. It is refused if either account isn't live or a block exists. No other operation can create an accepted friendship directly.
- No creates no friendship or request, and San isn't told.

**Replacing an "add me" link:** `reset_friend_code()` gives the caller a new random code. The old one stops working at once. Existing friendships and pending requests are unchanged.

**Tables**

| Table | In the open sign-up slice |
|---|---|
| cohort_invites, invite_failures, issued_invite_codes, pending_signups | Removed by a new migration, once nothing uses them. Existing members keep their accounts |
| code_sends | Kept, and extended to limit code emails per address, per network address and in total. Its plain SHA-256 hash becomes a keyed hash, because the rows are kept longer |
| account_deletions | Kept as it is |
| sign-up settings | New, service-only: sign-up on or off, the member limit and San's account ID |

Any new limit counter stores keyed hashes only, never an email or raw IP address, and is deleted once its time window ends. New tables follow every rule in this file: RLS, an access matrix row and pgTAP tests.

**Tests it needs:** two people joining for the last place, joining while sign-up is switched off, each email limit, the same answer for known and unknown addresses, creating an account directly through Auth (refused), a second welcome answer, a welcome yes across a block, an old link after a reset, and report, block and deletion with a pending request open.

## Access matrix

Each cell lists every allowed operation, including privileged workflows. "None" means denied. Parent cascades and the stated SET NULL run only during an authorized removal. "Via" means a checked operation with no direct client write. Other members read profiles only through the projection. Unrestricted table change streams are not enabled.

| Table | SELECT | INSERT | UPDATE | DELETE |
|---|---|---|---|---|
| analytics_delivery | Sender service; `privacy-check` and `set_bite` read the tray's `log` row internally (see Privileged operations) | Action services and `track` | Sender marks delivery once | Service after collection; account cascade |
| profiles | Self in full; friends, and the addressee of a pending request, get name, id and equipped outfit; the exact code lookup above; lifecycle service checks live status | Via redemption | Self `outfit` only; service sets `deleting_at` | Account cascade only |
| cohort_invites | San and redemption service | San | Redemption service consumes once | San revokes unused invites; used invites go with the account |
| friendships | Unblocked endpoints | Via request, as pending | Via acceptance as above | Either endpoint; block trigger |
| blocks | Blocker only | Via block, as self | None | Blocker only |
| trays | Visible rows; the owner also sees their own `uploading` row; lifecycle service for its scoped work | Via owner reservation, as `uploading` | Owner changes category on saved live rows and sets `owner_notice_seen_at` once; lifecycle service makes every status change, including quarantine, and sets `next_check_at` | Via owner or San's moderation cleanup |
| privacy_checks | Owner of a visible tray; check service | Check service starts an attempt | Check service finalizes a pending attempt once | Tray cascade only |
| bites | Biter or tray owner, while the tray is visible to both and they are still friends | Via `set_bite`, as self, on a friend's visible tray | None | Via `set_bite`, as self, under the same condition |
| waves | Either endpoint while friends | Self as `from_id`, to a current friend, via the rate-limited operation | None | None |
| wave_cooldowns | Wave operation only | Wave operation | Wave operation | Account cascade only |
| hall_seen | Self as viewer, on a friend's visible tray | Same as SELECT | None | None |
| reports | Reporter; San for moderation; deletion service for the tally | Via self, on a visible other profile (including the sender of a pending request) or a friend's visible tray | San changes status only | Account cascade only |
| report_reasons | San and deletion service | Deletion service | Deletion service increments total | None |
| outfit_items | Self-owned items; grant service; San | San seeds the catalog | None | None |
| user_outfit_items | Self; scoped grant and rendering operations | Redemption or award trigger | None | Account cascade only |
| achievements | Only those awarded to self; San; award operation | San seeds the catalog | None | None |
| user_achievements | Recipient and San | San, via manual award | None | Account cascade only |
| invite_failures | Invite check only | Invite check and sign-up start | None | Invite check and purge job, after 15 minutes |
| issued_invite_codes | Invite check only | Trigger on a new invite | None | None |
| account_deletions | Deletion, redemption, preview and cleanup operations; `account_state` tells a caller only about their own account | Deletion service | None | Account cascade only |
| pending_signups | Sign-up and cleanup operations | Sign-up start | Sign-up start | Sign-up start, redemption, deletion service and cleanup; invite cascade |
| code_sends | Sign-up start only | Sign-up start | Sign-up start | Failed-send release and cleanup |

`bite_counts`:
- It accepts only visible shared tray IDs and checks each one separately. Inaccessible IDs and missing IDs are both left out.
- It counts only biters who can still see the tray and have no block in either direction with the viewer or the owner.
- It never returns who bit.

## Privileged operations

These run as definer or with the service role. Each reads only what is listed here and returns only what is listed here. Friends never receive raw Bite, check or outbox rows, or any `log_id`.

| operation | reads | writes | returns |
|---|---|---|---|
| `is_tray_visible(viewer, tray)` (private helper) | trays, friendships, blocks, reports, profiles (live status) | nothing | yes or no |
| `bite_counts(tray_ids)` | the helper, bites, blocks | nothing | a count for each visible tray |
| `set_bite(tray_id, on, app_version, platform)` | the helper, bites, the tray's `log` row in analytics_delivery (for `log_id`) | bites, the `bite` outbox row | nothing |
| `photo-urls` (Edge) | the helper, trays | nothing | signed URLs (see Storage) |
| `save-tray` (Edge) | the caller's `uploading` tray and its object | trays, privacy_checks, the `log` outbox row | the saved status |
| `privacy-check` and its recovery and expiry jobs (Edge) | the tray, its object, privacy_checks, the tray's `log` row (for `log_id` and build details) | trays, privacy_checks, the `share` outbox row, purge requests | nothing to clients |
| wave operation | friendships, blocks, wave_cooldowns, profiles (live status) | waves, wave_cooldowns, the `wave` outbox row | nothing |
| `track` (Edge) | profiles (live status of the caller) | the `hall_visit` or `invite` outbox row | nothing |

When a friendship ends, that pair's waves, Bites and hall markers are removed internally so they can't reappear if the two become friends again. This cleanup trigger is the only extra DELETE privilege on those three tables.

No push tokens are stored, and there are no social notifications in the pilot. Sounds and haptics are local responses to posting, Bites and hall actions.

## Storage

Bucket and keys:
- The bucket `tray-photos` is private. RLS is applied to `storage.objects`.
- The only key, relative to the bucket, is `{owner_id}/{tray_id}.jpg`. Object paths from a client are never accepted.

Upload:
- The bucket limits uploads to JPEG and at most 1 MB.
- The only client INSERT allowed is one upload, by the authenticated owner, into the empty key of their own `uploading` tray.
- Clients have no UPDATE, upsert, DELETE, copy, move, listing or direct download. Nothing can overwrite a stored photo, not even its owner.
- `save-tray` validates the file before the log is saved (see trays). `privacy-check` only reads files that passed.

Reading and URLs:
- The Edge Function `photo-urls` takes tray IDs and applies the visible-tray rule for the caller. It leaves out inaccessible IDs. Clients can't create signed URLs any other way.
- **Friends** get a URL only for a `shared` tray, lasting at most 10 minutes.
- **The owner** gets a URL for their own `checking`, `check_failed` (before `check_cutoff_at`) or `private` tray, lasting at most 60 seconds.
- **No URL** is issued for an `uploading`, `blocked` (quarantined or purge pending), `deleting` or purged tray, or for any unchecked tray at or after its cutoff. This holds for everyone, including the owner and including while a purge is failing.
- Each response includes the URL's expiry time, which clients use as the display expiry (see privacy-rules.md).
- Only `privacy-check` reads photo contents directly.

Deletion:
- Only cleanup operations delete objects, through the Storage API, and the cleanup service may list keys within its scope to check its work.
- See privacy-rules.md for the order of steps.

## Required pgTAP and integration tests

- **Coverage:** test all four operations on every table above, on Storage, and on each RPC and Edge Function.
- **Callers:** anonymous, owner, friend, pending requester, stranger, former friend, and both sides of a block.
- **Projections:** check the permitted public fields separately from the private columns.
- **Attacks and races:** probes about unrelated pairs, changing a friendship's IDs, concurrent accept and block, mixed hidden and visible IDs (in `bite_counts` and `photo-urls`), arbitrary outfit keys, spoofed reports, and hall-marker FK probes.
- **After changes:** repeat the checks after a report and after deletion.
- **End to end:** object replacement, URL expiry, failed cleanup, late check decisions, purging of unsafe photos at once, background retries keeping a failed photo owner-only, and the purge and owner notice after 24 hours without a result.
- **Second review:**
  - URL replay in a second session and signed out, including while a purge is failing.
  - No URL for `uploading`, quarantined, purge-pending, purged or past-cutoff trays.
  - A `safe` result exactly at `check_cutoff_at`, and a stalled scheduler: the expiry still happens and reads are still denied.
  - Exhausting attempts early, which gives the purge and the neutral notice.
  - A mislabelled file and a JPEG with location metadata, which give no log, a purge and a retake.
  - A third friend who sees a count but no Bite, check or outbox row.
  - Tray deletion before and after dispatch, which leaves metrics unchanged.
  - A week-4 Bite on a week-1 tray, which doesn't count as a week-4 log.
  - Unfriend and refriend inside 24 hours, which blocks a second wave in the same direction and brings back no old interactions.
  - An app event replayed by a second device after account deletion is rejected.
  - Display expiry with an idle foreground hall and a delayed widget refresh.
