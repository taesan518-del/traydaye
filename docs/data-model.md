# Pilot data model

## Open guesses
1. Background retry schedule after an `error` or `timeout`: attempts at 1 min, 5 min, 15 min, 1 h, 3 h, 6 h, 12 h and 24 h after `saved_at`, so 9 attempts at most. The owner's "Try again" runs the next scheduled attempt early, but doesn't add attempts or extend the 24 hours.
2. Signed photo URLs last at most 10 minutes.
3. A display name is the first name San enters on the member's invite. Nobody can change it in the app.
4. The owner is told about a purge in the app (a one-time notice and a label on the log entry), not by push notification, since the pilot has no push notifications.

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
| display_name | text | copied from the invite at redemption; clients cannot change it |
| friend_code | text unique | random, 8 characters; readable by its owner only |
| outfit | jsonb | map from a subset of `head`, `face`, `body` to owned outfit_items IDs in the matching slot; extra keys, nested values and unknown items are rejected |
| deleting_at | timestamptz null | set by the deletion service |

### cohort_invites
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
| saved_at | timestamptz null | set once, when the upload is verified |
| shared_at | timestamptz null | only `shared` rows have it; cleared on quarantine or deletion |
| photo_purged_at | timestamptz null | set when the object is deleted but the log is kept |
| purge_reason | enum null | `unsafe`, `check_expired`, `patient_info_report`; set with `photo_purged_at` |
| next_check_at | timestamptz null | when the background retry runs next; set only while `check_failed` |
| owner_notice_seen_at | timestamptz null | set once by the owner after seeing the purge notice |

Every photo is checked, whatever its intent:
1. A new tray starts as `uploading`. When the upload is verified it becomes `checking` with attempt 1.
2. A `safe` result makes it `private` (private intent) or `shared` (share intent).
3. An `unsafe` result makes it `blocked` and purges the object.
4. An `error` or `timeout` result makes it `check_failed`. The photo stays owner-only and unshared, and the server retries it in the background on the schedule above, for up to 24 hours after `saved_at`. A later `safe` or `unsafe` result applies as in steps 2 and 3. If the last attempt still can't check it, the object is purged, `purge_reason` becomes `check_expired`, and the owner is notified in the app.
5. Retries stop if the tray is being deleted, quarantined or its account frozen.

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

No text from the model is stored.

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

Each direction allows one wave per rolling 24 hours, checked under the pair lock. A reverse wave is allowed straight away. Waves are never generated by the system.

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
This outbox holds only the events the server commits: `sign_up`, `log`, `share`, `wave` and `bite`. `hall_visit` and `invite` are sent from the app (see analytics-events.md).

| column | type | notes |
|---|---|---|
| event_id | uuid PK | random; sent as `$insert_id` |
| actor_id | uuid | |
| tray_id | uuid null FK trays, cascade | `log`, `share` and `bite` only |
| event | enum | `sign_up`, `log`, `share`, `wave`, `bite` |
| occurred_at | timestamptz | |
| app_version | enum | approved builds |
| platform | enum `ios`, `android` | |
| log_id | uuid null | random correlation ID, `log`, `share` and `bite` only |
| attempt | smallint null | `share` only |
| intent | enum null | `log` only |
| result | enum null | `share` only |
| is_wave_back | boolean null | `wave` only |
| action | enum `added`, `removed` null | `bite` only |
| delivered_at | timestamptz null | |

A check constraint requires exactly the fields for each event. There is no free-form JSON.

Delivery rules:
- A row is queued in the same transaction as the action.
- The `log` row is the source of the `log_id` and the original build details used by later `share` events. There is one `sign_up` per actor and one `share` per tray and attempt.
- Only the event fields are sent, never the whole row.
- Delivered rows are kept until collection ends or the account is deleted, so retries can be suppressed.
- Sending stops when an account is frozen, and in-flight sends finish before the PostHog deletion.

## Access matrix

Each cell lists every allowed operation, including privileged workflows. "None" means denied. Parent cascades and the stated SET NULL run only during an authorized removal. "Via" means a checked operation with no direct client write. Other members read profiles only through the projection. Unrestricted table change streams are not enabled.

| Table | SELECT | INSERT | UPDATE | DELETE |
|---|---|---|---|---|
| analytics_delivery | Sender service | Action services | Sender marks delivery once | Service after collection; parent cascades |
| profiles | Self in full; friends get name, id and equipped outfit; the exact code lookup above; lifecycle service checks live status | Via redemption | Self `outfit` only; service sets `deleting_at` | Account cascade only |
| cohort_invites | San and redemption service | San | Redemption service consumes once | San revokes unused invites; used invites go with the account |
| friendships | Unblocked endpoints | Via request, as pending | Via acceptance as above | Either endpoint; block trigger |
| blocks | Blocker only | Via block, as self | None | Blocker only |
| trays | Visible rows; the owner also sees their own `uploading` row; lifecycle service for its scoped work | Via owner reservation, as `uploading` | Owner changes category on saved live rows and sets `owner_notice_seen_at` once; lifecycle service makes every status change, including quarantine, and sets `next_check_at` | Via owner or San's moderation cleanup |
| privacy_checks | Owner of a visible tray; check service | Check service starts an attempt | Check service finalizes a pending attempt once | Tray cascade only |
| bites | Biter or tray owner, while the tray is visible to both and they are still friends | Via `set_bite`, as self, on a friend's visible tray | None | Via `set_bite`, as self, under the same condition |
| waves | Either endpoint while friends | Self as `from_id`, to a current friend, via the rate-limited operation | None | None |
| hall_seen | Self as viewer, on a friend's visible tray | Same as SELECT | None | None |
| reports | Reporter; San for moderation; deletion service for the tally | Via self, on a visible other profile or a friend's visible tray | San changes status only | Account cascade only |
| report_reasons | San and deletion service | Deletion service | Deletion service increments total | None |
| outfit_items | Self-owned items; grant service; San | San seeds the catalog | None | None |
| user_outfit_items | Self; scoped grant and rendering operations | Redemption or award trigger | None | Account cascade only |
| achievements | Only those awarded to self; San; award operation | San seeds the catalog | None | None |
| user_achievements | Recipient and San | San, via manual award | None | Account cascade only |

`bite_counts`:
- It accepts only visible shared tray IDs and checks each one separately. Inaccessible IDs and missing IDs are both left out.
- It counts only biters who can still see the tray and have no block in either direction with the viewer or the owner.
- It never returns who bit.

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
- `privacy-check` confirms the file is 1080 × 1080 with no metadata before calling Gemini. Anything else is rejected and purged.

Reading and URLs:
- The Edge Function `photo-urls` takes tray IDs and applies the visible-tray rule for the caller. It returns signed URLs that last at most 10 minutes and leaves out inaccessible IDs. Clients can't create signed URLs any other way.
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
