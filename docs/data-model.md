# Pilot data model

## Open guesses
1. Background retry schedule after an `error` or `timeout`: attempts start at 1 min, 5 min, 15 min, 1 h, 3 h, 6 h, 12 h and 23 h 45 min after `saved_at`, so 9 attempts at most. The hard cutoff is `check_cutoff_at` = `saved_at` + 24 hours, whatever the attempt count. The owner's "Try again" runs the next scheduled attempt early, but doesn't add attempts or move the cutoff.
2. Signed photo URLs last at most 10 minutes for a friend's shared photo, and 60 seconds for the owner's own photo that isn't shared.
3. Members enter their own full name and username when joining. Nobody can change either in the app.
4. The owner is told about a purge in the app (a one-time notice and a label on the log entry), not by push notification, since the pilot has no push notifications.
5. A reverse wave sent before the current friendship was accepted doesn't make a new wave a "wave back".

## Status
San decided on 23 Dec 2026 to replace invites with open sign-up, and to add member search. The order is in docs/spec.md. Open sign-up is built (slice 03), and so is the friends slice (slice 04).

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
| first_name | text | entered when joining; clients cannot change it afterwards |
| last_name | text null | as `first_name`; missing only for someone who joined with an invite, until they next open the app |
| username | text unique null | chosen when joining; clients cannot change it afterwards; missing only together with `last_name` |
| outfit | jsonb | map from a subset of `head`, `face`, `body` to owned outfit_items IDs in the matching slot; extra keys, nested values and unknown items are rejected |
| welcome_answered_at | timestamptz null | set once when the member answers the welcome offer |
| deleting_at | timestamptz null | set by the deletion service |

### friendships
| column | type | notes |
|---|---|---|
| requester_id | uuid | composite PK with addressee_id |
| addressee_id | uuid | the two IDs must differ; each pair is unique regardless of direction |
| status | enum `pending`, `accepted` | |
| created_at | timestamptz | |
| responded_at | timestamptz null | set only on acceptance |

Requests:
- Members find each other with `search_members` (see "Friends slice"). Searches and requests are rate-limited. There is no friend code, link or full member list.
- A request takes the chosen member's `id`, checks again that both accounts are live and unblocked, and records the caller as requester.
- The addressee of a pending request sees the requester's name, username and avatar. Neither sees the other's trays until the request is accepted.
- Only the original addressee can accept a pending request, and neither ID can change. Blocks are checked again under the pair lock.
- Nobody becomes friends automatically. For the welcome offer, San's acceptance is given in advance.

### blocks
| column | type | notes |
|---|---|---|
| blocker_id | uuid | composite PK with blocked_id; the two IDs must differ |
| blocked_id | uuid | |
| created_at | timestamptz | |

A block deletes any pending or accepted friendship in the same transaction. Unblocking never restores the friendship. While a block exists in either direction, neither person appears in the other's search or can send a request.

### trays
| column | type | notes |
|---|---|---|
| id | uuid PK | |
| owner_id | uuid | |
| procedure_category | enum | one of the ten categories listed under "What slice 02a built" |
| tray_date | date | the member's own calendar day, today or earlier |
| save_key | uuid | unique per owner; makes a repeated save harmless |
| intent | enum `private`, `share` | fixed at capture |
| status | enum | `uploading`, `checking`, `private`, `shared`, `blocked`, `check_failed`, `deleting` |
| created_at | timestamptz | |
| saved_at | timestamptz null | set once by `save-tray`, after the file is validated |
| check_cutoff_at | timestamptz null | `saved_at` + 24 hours, set with `saved_at` |
| shared_at | timestamptz null | only `shared` rows have it; cleared on quarantine or deletion |
| photo_purged_at | timestamptz null | set only after the object's absence is confirmed; the log is kept |
| purge_reason | enum null | `unsafe`, `check_expired`, `patient_info_report`; set with `photo_purged_at` |
| blocked_for | enum[] | the coded reasons a `blocked` photo failed its check, copied from `privacy_checks` so its owner can be told; empty otherwise |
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

The status can never be set by writing it directly. There is no caption and no client-supplied path. Category totals count the owner's saved logs by `tray_date`, including blocked, failed and purged ones.

#### What slice 02a built
San approved the ten categories on 23 Dec 2026. The rest follows the contract above, with these differences until later slices:
- **`procedure_category`** is `exam`, `scale_clean`, `filling`, `endo`, `extraction`, `crown_bridge`, `denture`, `implant`, `kids` or `other`.
- **`tray_date` (date)** is the calendar day in the member's own time zone, today or earlier. The calendar, weeks and yearly totals use it, not `saved_at`. It is a plain date, so travel never moves a tray to another day.
- **`save_key` (uuid)** is chosen by the app once per save and is unique per owner. Repeating a save whose answer was lost returns the same tray, and repeating one whose tray was deleted is refused.
- **Not built yet:** `intent`, `shared_at`, the status `shared`, and editing a tray's category and date after saving (the edit a tray slice in docs/spec.md; the new date must be today or earlier).
- **Totals** come from `my_log(month)`, which runs as the caller under RLS. Weeks run Monday to Sunday. They are counted over all time and are never reset, but deleting the only tray in a week removes that week.
- **Locking:** a tray operation shares a lock on its owner's `auth.users` row, which account deletion takes exclusively, and then locks the tray. A tray is therefore never saved in a frozen account.

#### What slice 02b built
The privacy check, for private logs only. There is no sharing yet.
- **Start.** `finish_tray` saves the tray, queues its `log` event and starts attempt 1 in one transaction. The database then calls `privacy-check` with the attempt's claim.
- **Finish.** `finish_check` is the only way to `private` or `blocked`. A missing key, an error, an unclear answer or a late one leaves the tray `check_failed`.
- **Recovery.** A job runs every minute (`run_privacy_checks`). It times out attempts past their deadline and starts those that are due, at most 20 a minute.
- **Keeping photos.** `private.photo_may_stay` is the one rule for links and purging: a `private` tray's photo stays, and an unchecked one stays until its cutoff.
- **After nine failed attempts** the photo stays until the cutoff, 15 minutes later, instead of being purged at once.
- **Notice.** The app lists purged trays with no `owner_notice_seen_at`, and `mark_notices_seen(tray_ids)` sets it once when the owner taps OK.
- **Displayable photos.** `save-tray` reads the whole JPEG, to its last pixel, before it is stored.
- **Sending.** `privacy-check` calls `start_send(claim)` just before it sends the photo to Gemini, and `end_send(claim)` after. `start_send` works once per attempt and refuses when the tray or account is being deleted. Deletion can't begin while a photo may be on its way: `begin_tray_deletion` and `begin_account_deletion` refuse with `object_in_use`, and the delete functions ask again for up to 24 seconds. The hold lasts until `end_send`, or until five seconds after the last moment the photo may be sent. `hold_sending` first stops the account's other photos from starting.
- **Trays saved before this slice** and still inside their 24 hours get a first check. They get no `log` event, because the build they came from isn't known. No real member had joined.
- **Calendar.** `my_log` gives each day the latest tray whose photo is still there, or a tray without a photo if none is left. The count is of every tray logged that day.
- **Reasons.** The owner can read `trays.blocked_for`, never `privacy_checks`.
- **Retake** (San, 24 Dec 2026) puts the new photo in the entry whose photo was deleted, so the entry is counted once.
  - Only a tray whose photo the privacy rules deleted, or whose cutoff has passed, can be retaken.
  - The new photo is a new `trays` row with its own ID, path, nine attempts and 24 hours. While it uploads, `retake_of` names the entry and nothing else changes, so a cancelled or failed retake leaves the entry and its notice alone.
  - `finish_tray` swaps the two in one transaction. The new row takes the entry's `tray_date`, category and `saved_at`. The entry's `log` event moves to it, and no second event is queued. The old row goes, and its save key is remembered so that a late copy of the first save adds nothing.
  - If the entry was deleted or retaken elsewhere meanwhile, the retake is refused and its photo removed. Deleting an entry ends every retake of it that is still uploading, and is confirmed only once those photos are gone too. The entry is always locked before its retakes.
  - **Old IDs.** `private.replaced_trays` leads from every earlier ID of an entry to its newest. `delete-tray` deletes the entry as it is now, whichever ID it is given, and confirms only when no version has a row or a photo left.
  - Retries are timed from 24 hours before `check_cutoff_at`, because `saved_at` can be older than the photo.
- **Not built:** the owner's "Try again" (San decided against it, 24 Dec 2026), and any way for a member to read `privacy_checks`.

### privacy_checks
| column | type | notes |
|---|---|---|
| tray_id | uuid FK trays, cascade | composite PK with attempt |
| attempt | smallint 1 to 9 | |
| started_at | timestamptz | reset when the check service claims the attempt; the 15 seconds run from here |
| claim | uuid unique | random; proves the database asked for this attempt; works once |
| claimed_at | timestamptz null | |
| result | enum null | `safe`, `unsafe`, `error`, `timeout`; null while pending, set once |
| reasons | enum[] | `face`, `screen`, `name`, `xray`, `patient_document`; empty unless `unsafe` |
| model | text null | the Gemini model used; text, so changing the model needs no migration |
| duration_ms | int null | nonnegative, set once |
| sending_until | timestamptz null | until when the photo may be on its way to Gemini; set by `start_send`, cut short by `end_send` |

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
This outbox holds all six events. `sign_up`, `log`, `share`, `wave` and `bite` are queued by the server action. `hall_visit` is queued by the authenticated `track` function (see analytics-events.md).

San removed a seventh event, `invite`, on 23 Dec 2026. The current code's event type still lists it, but a check refuses it and nothing sends it.

| column | type | notes |
|---|---|---|
| event_id | uuid PK | random; sent as `$insert_id` |
| actor_id | uuid | |
| tray_id | uuid null FK trays, SET NULL | `log`, `share` and `bite` only; set to null when the tray is deleted |
| event | enum | `sign_up`, `log`, `share`, `wave`, `bite`, `hall_visit` |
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
`account_deletions` and `code_sends` support sign-up and account deletion. San approved listing them here on 22 Dec 2026. `code_limits` came on 25 Dec 2026, when San asked for limits on code emails. `deleted_saves` and `photo_sweeper` came with slice 02a, and `replaced_trays` and `send_holds` with slice 02b.
- **The app can't read or write them.** They are in the `private` schema, which the API doesn't expose. RLS is on with no policies, and `anon`, `authenticated` and `service_role` have no privileges on them. Only the database's own checked functions, triggers and cleanup jobs use them.
- None of them holds a name, an email address or a raw IP address. `email_hash` isn't secret from someone who already knows the address, so its rows are short-lived. A network is kept only as a hash keyed with the server's secret.
- Cleanup jobs run every 15 minutes, so a row can outlast the limits below by up to about 15 minutes.

#### account_deletions
Records that an account's deletion has started, even if it has no profile yet, so it can't join while deletion finishes.

| column | type | notes |
|---|---|---|
| user_id | uuid PK FK auth.users, CASCADE | |
| requested_at | timestamptz | first request; repeats don't change it |

- **Kept:** until the Auth user is removed, normally within the same request. If that removal fails, the cleanup job removes the user, and this row with it, once the request is an hour old.

#### code_sends
Reserves each new member's code email before Auth is asked to send it, so an address gets at most one a minute, even from overlapping requests.

| column | type | notes |
|---|---|---|
| email_hash | bytea PK | SHA-256 hash of the address |
| send_id | uuid | identifies the attempt, so only that attempt can release it after a failed send |
| reserved_at | timestamptz | |
| network | text | the network it was counted for, as in `code_limits`, so a failed send can be taken off the count |

- **Kept:** it stops another email for one minute. The cleanup job, which runs every 15 minutes, then deletes it, so a hash is kept for up to about 16 minutes. A send that Auth reports as failed is deleted at once, and so is one whose address deletes its account.

#### code_limits
Counts requests for a code, for each address and each network, in the hour that starts with the first one.

| column | type | notes |
|---|---|---|
| kind | text | `address`, `network` or `member`; composite PK with subject |
| subject | text | SHA-256 hash of the address, or keyed hash of the network. For `member`, both: this member's address is already counted for this network. |
| window_start | timestamptz | when the hour began |
| used | integer | |

- **Limits:** 6 emails for one address, 150 requests for one network (one IPv4 address, or one IPv6 /64). A send that failed isn't counted. A member counts for a network once an hour, however often they ask.
- **Kept:** the cleanup job deletes a count once its hour is over, so for up to about 75 minutes. Deleting an account deletes its address's count at once.

#### deleted_saves
Remembers which saves were deleted, so a late copy of a save can't bring its tray back.

| column | type | notes |
|---|---|---|
| owner_id | uuid FK auth.users, CASCADE | composite PK with save_key |
| save_key | uuid | the random key of the deleted save; nothing about the tray |

- **Kept:** until the account is deleted.

#### replaced_trays
Leads from the ID an entry had before a retake to its newest one, so that a phone still showing the old one can delete the entry.

| column | type | notes |
|---|---|---|
| old_id | uuid PK | |
| owner_id | uuid FK auth.users, CASCADE | |
| new_id | uuid | always the newest, however many retakes there were |

- **Kept:** until the account is deleted.

#### send_holds
Stops new photos being sent to Gemini while an account waits to be deleted.

| column | type | notes |
|---|---|---|
| user_id | uuid PK FK auth.users, CASCADE | |
| held_until | timestamptz | 30 seconds after `delete-account` asked |

- **Kept:** until the account is deleted. After `held_until` it does nothing.

#### photo_sweeper
One row that lets the scheduled job call `sweep-photos`. It holds nothing about members.

| column | type | notes |
|---|---|---|
| project_url | text | the project's own address, recorded by `save-tray` before any photo can exist |
| token | uuid null | proves the call came from the job; works once |
| token_expires_at | timestamptz null | two minutes after the token was made |

### Account locking
Joining, deletion, cleanup and sending a code can overlap for the same account. They all follow one rule:
1. Take one database-wide lock (`private.lock_accounts`) until the step commits, so our own steps run one at a time. Nobody waits on Auth or email while holding it.
2. Lock the account's `auth.users` row. Supabase Auth can't take the first lock, but it locks this row whenever it verifies, signs in or removes a user.
3. Only then read the current state and decide.

What happens in each overlap:

| Steps | If the first one wins | If the second one wins |
|---|---|---|
| join, deletion | the new profile is frozen and its `sign_up` cancelled | the join is refused |
| join, cleanup | the account, profile and event are kept | the join is refused |
| join, another join with the same username | the first joins, the second is told it is taken | the reverse |
| deletion, cleanup | the frozen account is kept for an hour for the app to finish | nothing is left to delete |
| sending a code, cleanup | the account counts as active for another hour | Auth creates a fresh account and sends the code |
| sending, sending to the same address | one email; the second start is told a code was just sent | the reverse |

- Cleanup removes people who haven't joined an hour after their last sign-up step: created, sent a code or signed in. It never removes a joined account unless its owner asked for deletion and that stalled for an hour.
- **Waits at 100 people:** measured on 24 Dec 2026 on a local database. 100 people asked for a code and joined, 50 at the same moment, twice. Each step took 0.04 to 0.10 seconds on average including the wait, and none failed. One lock for everyone is fine at this size.

## Open sign-up slice
Built in slice 03 (`20261225000100`). There are no invites.
- **Only our server function creates accounts.** Supabase Auth's own public sign-up stays off. The Edge Function `join` has two actions: `start` asks for a code, and `complete` joins.
- **`start`** treats new and returning members alike. A new address becomes an unconfirmed account, and Auth's invite email carries its first code. An address that already has an account gets the normal sign-in code, which the app asks Auth for.
- **The email is verified first.** An account is unverified until the emailed 6-digit code is entered. No session can reach pilot data until joining finishes.
- **Joining** (`join_traydaye`) follows the locking rule above. In one transaction it checks that the account is live, verified and not already a member, then creates the profile with the name and username, and the `sign_up` event. The starter items and founding sunglasses come with the avatar slice.
- **`first_name` and `last_name`:** 1 to 30 characters each. Letters, spaces, hyphens and apostrophes only, starting with a letter. Curly apostrophes become straight, and extra spaces go.
- **`username`:** 3 to 20 characters. Lowercase letters, digits and underscores only; capitals are turned into lowercase. The unique constraint decides if two people choose the same one at once. A taken username is refused with "That username isn’t available", and nothing about who has it. It becomes free again when its account is deleted.
- **Reserved usernames** (`20261225001100`): names that could pass for San or TrayDaye, such as `admin`, `support`, `traydaye` and `san`, with underscores, extra digits or lookalike digits (`s_a_n`, `san1`, `the_san`, `adm1n`). They are refused like a taken one. Names that only contain one, such as `sandra`, are free. San joins with any free username, then runs `select private.claim_username('their_username', 'san');` in the SQL editor.
- **Half-finished sign-ups** carry on at the names screen, on the same phone or after signing in again.
- **Limits:** one code email a minute per address (`code_sends`, and Auth's own limit for members), 6 emails an hour for an address that hasn't joined, 150 requests an hour for a network (`code_limits`), and removal of unfinished accounts after an hour. Deleting an account also forgets its last code email, so the same address can join again at once.
- **Accounts made with invites** existed only in local databases. The migration deletes nobody: such a member keeps their first name and is asked for a last name and username next time, with no second `sign_up` event. The local ones were then cleared by hand.

## Friends slice
Built in slice 04. Clients can't read or write `friendships`, `blocks`, `reports` or `report_reasons`. Everything goes through functions that take the caller from the session.

| Function | Answers |
|---|---|
| `search_members(query)` | up to 20 people, or `too_short`, `rate_limited`, `not_member` |
| `member_card(id)` | one person, or null |
| `my_connections()` | friends, requests received and requests sent |
| `send_friend_request(id)` | `sent`, `received` (they asked first), `friends`, `not_found`, `rate_limited` |
| `answer_friend_request(id, accept)` | `friends`, `declined`, `not_found` |
| `cancel_friend_request(id)`, `remove_friend(id)` | what is left: `none` or `friends` |
| `welcome_offer()`, `answer_welcome(id, accept)` | San or null; `friends`, `declined`, `answered`, `not_found` |
| `block_member(id)`, `unblock_member(id)`, `my_blocks()` | `blocked`, `unblocked`, the caller's own blocks |
| `report_member(id, reason)` | `reported`, `not_found`, `invalid_reason`, `rate_limited` |

- **What one member sees of another:** `id`, first and last name, username, and how the two stand (`none`, `sent`, `received`, `friends`). Never an email address. The outfit joins when avatars are drawn.
- **Hidden and missing look the same:** someone who doesn't exist, hasn't finished joining, is being deleted, or has a block with the caller in either direction gives the same answer.
- **Locking:** every change to a pair holds both `auth.users` rows, lowest ID first, and then a lock on the unordered pair. Account deletion takes its user exclusively, so it waits for the change or the change finds nobody.

Search:
- It ignores capitals and matches from the start of `first_name`, `last_name`, the two together with a space, or `username`. "Min" finds Mina. It doesn't match the middle of a name.
- It needs at least 2 characters, so it can't be used to list everyone at once. An @ in front of a username is ignored.
- The search text isn't stored or logged.

Requests:
- Asking someone who has already asked you returns `received`. It never makes the two friends by itself.
- Declining and withdrawing remove the row, and the other person isn't told. They can ask again.

Limits (`member_limits`): 60 searches a minute, 30 requests an hour and 20 reports an hour for each member.

Welcome offer:
- San's account is a server-side setting (`welcome_friend`). San sets it in the Supabase SQL editor with `select private.set_welcome_friend('username');`. The app only sends back the ID it was shown, which must still match. Until it is set, nobody sees an offer.
- `answer_welcome(id, accept)` works once per member and sets `welcome_answered_at`.
- Yes creates an `accepted` friendship, with the new member as requester. If a request is already waiting between the two, it becomes the friendship. It is refused, and nothing is recorded, if San's account isn't live or a block exists. No creates nothing.
- A block with San, or a friendship with San that ends, closes an offer still waiting. After that the two need a request.

Reports:
- One open report for each reporter, person and reason. After San answers it, the same thing can be reported again.
- San reads `private.reports_to_read` in the SQL editor, and answers with `update public.reports set status = 'actioned' where id = '...'`, or `'dismissed'`.
- `tray_id` and tray reports come with the sharing slice.

#### member_limits, welcome_friend
Both are in the `private` schema, with no access for clients.
- `member_limits` (`user_id`, `action`, `window_start`, `used`): one row for each member and action. It never holds what was searched for.
- `welcome_friend` (`user_id`): at most one row. It goes if that account is deleted, and the offer stops.

## Access matrix

Each cell lists every allowed operation, including privileged workflows. "None" means denied. Parent cascades and the stated SET NULL run only during an authorized removal. "Via" means a checked operation with no direct client write. Other members read profiles only through the projection. Unrestricted table change streams are not enabled.

| Table | SELECT | INSERT | UPDATE | DELETE |
|---|---|---|---|---|
| analytics_delivery | Sender service; `privacy-check` and `set_bite` read the tray's `log` row internally (see Privileged operations) | Action services and `track` | Sender marks delivery once | Service after collection; account cascade |
| profiles | Self in full; other live, unblocked members get id, name, username and equipped outfit, only through search, requests, friendships and the welcome offer; lifecycle service checks live status | Via joining | Self `outfit` only; welcome operation sets `welcome_answered_at`; service sets `deleting_at` | Account cascade only |
| friendships | Via `my_connections`, `member_card` and search: unblocked endpoints | Via request, as pending; via the welcome offer, as accepted | Via acceptance, by the addressee | Via decline, cancel, remove or block, by either endpoint; account cascade |
| blocks | Via `my_blocks`: blocker only | Via block, as self | None | Via unblock: blocker only; account cascade |
| trays | Visible rows; the owner also sees their own `uploading` row; lifecycle service for its scoped work | Via owner reservation, as `uploading` | Owner changes category and `tray_date` (today or earlier) on saved live rows and sets `owner_notice_seen_at` once; lifecycle service makes every status change, including quarantine, and sets `next_check_at` | Via owner or San's moderation cleanup |
| privacy_checks | Check service only (slice 02b) | Check service starts an attempt | Check service finalizes a pending attempt once | Tray cascade only |
| bites | Biter or tray owner, while the tray is visible to both and they are still friends | Via `set_bite`, as self, on a friend's visible tray | None | Via `set_bite`, as self, under the same condition |
| waves | Either endpoint while friends | Self as `from_id`, to a current friend, via the rate-limited operation | None | None |
| wave_cooldowns | Wave operation only | Wave operation | Wave operation | Account cascade only |
| hall_seen | Self as viewer, on a friend's visible tray | Same as SELECT | None | None |
| reports | San for moderation; deletion service for the tally | Via self, on another member's profile found through search, a request or a friendship, or a friend's visible tray | San changes status only | Account cascade only |
| report_reasons | San and deletion service | Deletion service | Deletion service increments total | None |
| member_limits | The limited functions only | The limited functions | The limited functions | Account cascade only |
| welcome_friend | Welcome operations only | San, via `set_welcome_friend` | San | Account cascade only |
| outfit_items | Self-owned items; grant service; San | San seeds the catalog | None | None |
| user_outfit_items | Self; scoped grant and rendering operations | Joining or award trigger | None | Account cascade only |
| achievements | Only those awarded to self; San; award operation | San seeds the catalog | None | None |
| user_achievements | Recipient and San | San, via manual award | None | Account cascade only |
| account_deletions | Deletion, joining and cleanup operations; `account_state` tells a caller only about their own account | Deletion service | None | Account cascade only |
| deleted_saves | Save operation only | Tray deletion | None | Account cascade only |
| replaced_trays | Tray deletion only | Trigger when a retake is saved | The same trigger | Account cascade only |
| send_holds | `start_send` only | `delete-account` | `delete-account` | Account cascade only |
| photo_sweeper | Sweep operations only | `save-tray` | `save-tray` and sweep operations | None |
| code_sends | Sign-up start only | Sign-up start | Sign-up start | Failed-send release, account deletion and cleanup |
| code_limits | Sign-up start only | Sign-up start | Sign-up start and failed-send release | Account deletion and cleanup |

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
| `mark_notices_seen(tray_ids)` | the caller's purged trays | `owner_notice_seen_at`, once | nothing |
| `save-tray` (Edge) | the caller's `uploading` tray and its object | trays, the object, privacy_checks, the `log` outbox row | the saved status and tray ID |
| `delete-tray` (Edge) | the caller's tray and its object | trays, the object | whether it is confirmed gone |
| `my_log(month)` | the caller's trays, under RLS | nothing | totals, days, yearly categories and recent categories |
| `privacy-check` and its recovery and expiry jobs (Edge) | the tray, its object, privacy_checks, the tray's `log` row (for `log_id` and build details) | trays, privacy_checks, the `share` outbox row, purge requests | nothing to clients |
| wave operation | friendships, blocks, wave_cooldowns, profiles (live status) | waves, wave_cooldowns, the `wave` outbox row | nothing |
| `search_members(query)` | profiles, friendships, blocks | member_limits | id, name, username and relation of up to 20 matches |
| friend request, answer, cancel, remove, block and unblock | profiles (live status), friendships, blocks | friendships, blocks, member_limits | how the two stand now |
| `my_connections()`, `member_card(id)`, `my_blocks()`, `welcome_offer()` | profiles, friendships, blocks, San's account setting | nothing | id, name, username and relation |
| `report_member(id, reason)` | profiles (live status), blocks | reports, member_limits | the outcome |
| `answer_welcome(id, accept)` | profiles, friendships, blocks, San's account ID setting | friendships, `welcome_answered_at` | the outcome |
| `track` (Edge) | profiles (live status of the caller) | the `hall_visit` outbox row | nothing |

When a friendship ends, that pair's waves, Bites and hall markers are removed internally so they can't reappear if the two become friends again. This cleanup trigger is the only extra DELETE privilege on those three tables.

No push tokens are stored, and there are no social notifications in the pilot. Sounds and haptics are local responses to posting, Bites and hall actions.

## Storage

Bucket and keys:
- The bucket `tray-photos` is private. RLS is applied to `storage.objects`.
- The only key, relative to the bucket, is `{owner_id}/{tray_id}.jpg`. Object paths from a client are never accepted.

Upload:
- The bucket limits uploads to JPEG and at most 1 MB.
- Clients have no INSERT. The app sends the photo to `save-tray`, which checks it before it is stored, reserves the tray, uploads once to its empty key and saves it. (Changed in slice 02a from one direct client upload: nothing unchecked is ever stored.)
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
- **Sweep (slice 02a).** `photos_to_purge` compares Storage with `trays` and lists every photo that nothing may keep: its tray is gone, being deleted or past its cutoff, its upload died, or its owner is being deleted. `save-tray`, `delete-tray`, `photo-urls` and `delete-account` run it after answering. A database job also checks every five minutes and, if anything is waiting, calls `sweep-photos`, so nothing depends on somebody using the app.
- **Late uploads.** A trigger on `storage.objects` (`guard_tray_photo`) lets a photo into `tray-photos` only while its tray is `uploading`. It runs in the transaction in which Storage records a finished upload and locks the tray's row until that commits. Once a tray is abandoned or deleted, or its account is being deleted, an upload still running can't complete, however late, and Storage removes its bytes. `account_photos` closes an account's uploads before listing its photos, so an empty list stays empty.
- The account cleanup job keeps a stalled account, frozen, until its photos are gone.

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
