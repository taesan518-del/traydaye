# Pilot data model

## Invariants

This is a design contract for Supabase in Sydney. All timestamp fields are server-generated UTC timestamptz. IDs are UUIDs. Use fresh server IDs for new entities and never recycle them. All fields are required unless marked nullable. PK means primary key, FK means foreign key. User references point to auth.users with ON DELETE CASCADE, including both ends of social relationships. Other references restrict deletion unless specified. Catalog rows are immutable during the pilot.

Enable RLS on every table. Deny all privileges to anonymous callers and all unlisted operations to everyone. A member is an authenticated, live pilot account with a profile outside deletion. Derive self from auth.uid(), never a body parameter. Check live membership even with an unexpired JWT. Service credentials exist only in Edge Function secrets. San uses restricted dashboard operations for manual grants and moderation. Privileged operations below require explicit authorization even when bypassing RLS.

- Friend means an accepted pair of live members with no block either way. A stranger includes a former friend or pending request unless a rule explicitly covers that request.
- Visible tray means a live row owned by self, or a live friend's shared row with a safe decision for its immutable object. Exclude reports by the viewer about that tray in both cases. Require the same predicate for every feed, hall, widget, count and photo request. Deleting rows are never visible. Owner deletion and cleanup remain possible even when hidden.
- All functions run as invoker unless explicitly privileged. Keep relationship and visibility helpers private, revoke public execution, fix the search path and qualify objects for any definer function. Expose only the named caller-scoped operations to their intended roles. Return the same absence for missing and inaccessible targets. Check authorization before FK or uniqueness errors can reveal hidden IDs.
- Serialize pair changes on the unordered user pair and tray changes on the tray. Lock affected accounts in stable order before writes. Check both old and resulting rows, including RLS USING and WITH CHECK where applicable. Only the fields named for update can change. All entity IDs, keys, timestamps and derived fields are immutable to clients. Never grant unrestricted INSERT or UPDATE on a row containing privileged fields.

## Schema

### Profiles and admission

- **profiles** — id PK (user), display_name text (server-generated alias from a closed list), friend_code text unique (random eight characters), outfit jsonb, deleting_at nullable timestamp. Outfit is a map from a subset of head, face, body to owned outfit_items IDs in the matching slots. Reject extra keys, nested values and unknown items.
- **cohort_invites** — code text PK (random single-use secret issued by San), expires_at timestamp, used_by nullable user, used_at nullable timestamp. Both use fields start null. A used row cascades with the account and its code is never reissued.
- **friendships** — requester_id and addressee_id (users, composite PK), status enum (pending, accepted), created_at timestamp, responded_at nullable timestamp set only on acceptance. Require distinct endpoints and unique unordered pair.
- **blocks** — blocker_id and blocked_id (distinct users, composite PK), created_at timestamp.

Public sign-up is off. Only redeem-invite may create an account after email ownership verification by one-time code. Lock and reserve an unused unexpired invite for one redemption. Finalize consumption, profile, starter items and founding sunglasses atomically. Use an idempotent Auth provisioning step with cleanup of incomplete accounts. No session can access pilot data before finalization. Email stays in Auth.

Rate-limit exact friend-code or link lookup and requests. lookup_friend_code returns only id, display_name and equipped rendering projection to an unblocked member. No search or listing. A request must resolve the code again and bind the caller as requester. Only the original addressee can accept a pending request, with endpoints fixed. Recheck blocks under the pair lock. Blocking deletes pending or accepted friendship in the same transaction. Unblocking never restores it.

### Logs and checks

- **trays** — id PK, owner_id user, procedure_category enum (exam_hygiene, restorative, endodontic, extraction_surgical, prosthodontic, other), intent enum (private, share), status enum (uploading, private, checking, shared, blocked, check_failed, deleting), created_at timestamp, saved_at and shared_at nullable timestamps. No caption or client path. Only shared rows have shared_at. Clear it when deleting. Count completed, visible own logs by category using saved_at, including failed shares.
- **privacy_checks** — tray_id FK trays (cascade), attempt smallint 1–4, composite PK (tray_id, attempt), started_at timestamp, result nullable enum (safe, unsafe, error, timeout), reasons array of enum (face, screen, name, xray, patient_document), model enum of approved Gemini model IDs, duration_ms nullable nonnegative integer. Pending attempts have null result and duration. Finalize both once. Reasons default empty and are allowed only for unsafe. No model prose.

### Interactions

- **bites** — tray_id FK trays (cascade), user_id user, composite PK, created_at timestamp. One reversible Bite per friend per tray. No self Bite.
- **waves** — id PK, from_id and to_id (distinct users), created_at timestamp. One per direction per rolling 24 hours under the pair lock. A reverse wave is allowed immediately.
- **hall_seen** — viewer_id user, tray_id FK trays (cascade), composite PK, seen_at timestamp. Use the latest visible shared tray per friend ordered by shared_at then id descending. It is new until the viewer sees it. Never synthesize waves.
- **reports** — id PK, reporter_id user, tray_id nullable FK trays (SET NULL), reported_user_id user, reason enum (patient_info, inappropriate, harassment, other), status enum (open, actioned, dismissed), created_at timestamp. No notes. Preserve the hide while the tray exists regardless of status.
- **report_reasons** — reason PK (same enum as reports), total nonnegative integer. Service-only aggregate of incoming reports on deleted accounts. No identifiers or timestamps.

### Wardrobe

- **outfit_items** — id PK, slot enum (head, face, body), asset_key enum of bundled art, source enum (starter, founding, achievement). No public catalog of reward names.
- **user_outfit_items** — user_id user, item_id FK outfit_items, composite PK, unlocked_at timestamp.
- **achievements** — id PK, name and description from a fixed catalog, outfit_item_id unique FK outfit_items restricted to achievement source.
- **user_achievements** — user_id user, achievement_id FK achievements, composite PK, awarded_at timestamp. San awards manually. Grant the linked item in the same transaction. No automatic awards. For another visible avatar return only equipped slot and rendering key through the profile projection. Bundled art cannot conceal asset existence, so keep achievement names, criteria and item mappings server-side until earned.

### Analytics delivery

- **analytics_delivery** — event_id PK (random UUID used as $insert_id), actor_id user, tray_id nullable FK trays (cascade), event enum of the six names in analytics-events.md, occurred_at timestamp, app_version approved build enum, platform enum (ios, android), log_id nullable random UUID, attempt nullable smallint, delivered_at nullable timestamp. Store additional event fields as individually typed nullable columns matching the events table in analytics-events.md, with a check requiring exactly the fields for that event. No arbitrary JSON. Only log and share have tray_id and log_id. Keep the unique log event per tray as the source of the correlation ID and original build context for share. Require one sign_up per actor and one share per tray and attempt.
- Enqueue in the action transaction. Deduplicate app submissions by stable event_id scoped to the authenticated actor. Retain delivered rows until the end of collection or earlier deletion for retry suppression. Send only the explicit analytics projection, never the row. Stop sends on account freeze and drain in-flight deliveries before external deletion.

## Access matrix

Each cell specifies all allowed operations including privileged workflows. “None” denies the operation. Parent cascades and the stated SET NULL action run only during authorized removal. “Via” means a checked operation with no direct client mutation. Profile reads by others are projections only. Do not enable unrestricted table change streams.

| Table | SELECT | INSERT | UPDATE | DELETE |
|---|---|---|---|---|
| analytics_delivery | Emitter and check service for log context | Validated action services | Emitter marks delivery once | Service after collection, parent cascades |
| profiles | Self full, friends alias, id and equipped projection, exact lookup as above, lifecycle service checks live status | Via redemption | Self outfit only, service sets deleting_at | Account cascade only |
| cohort_invites | San and redemption service | San | Redemption service consumes once | San revokes unused, account cascade for used |
| friendships | Unblocked endpoints | Via request as pending | Via acceptance as above | Either endpoint, block trigger |
| blocks | Blocker only | Via block as self | None | Blocker only |
| trays | Visible rows, owner also sees own uploading row, lifecycle service for scoped work | Via owner reservation as uploading | Owner category on saved live rows, lifecycle service only for transitions including quarantine | Via owner or San moderation cleanup |
| privacy_checks | Owner of visible tray and check service | Check service starts attempt | Check service finalizes pending attempt once | Tray cascade only |
| bites | Biter or tray owner while tray visible to both and pair still friends | Self on visible friend's tray | None | Self under same visibility condition |
| waves | Either endpoint while friends | Self as from_id to current friend via rate-limited operation | None | None |
| hall_seen | Self as viewer on visible friend's tray | Same as SELECT | None | None |
| reports | Reporter and San for moderation, deletion service for aggregation | Via self on visible other profile or friend's visible tray | San changes status only | Account cascade only |
| report_reasons | San and deletion service | Deletion service | Deletion service increments total | None |
| outfit_items | Self-owned items, grant service and San | San seeds catalog | None | None |
| user_outfit_items | Self, scoped grant and rendering operations | Redemption or award trigger | None | Account cascade only |
| achievements | Entries awarded to self only, San and award operation | San seeds catalog | None | None |
| user_achievements | Recipient and San | San via manual award | None | Account cascade only |

bite_counts accepts only visible shared tray IDs, filters each independently and omits inaccessible and missing IDs alike. Count only biters still eligible to see that tray and unblocked in both directions with viewer and owner. Never return identities through counts. Remove pair-specific waves, Bites and markers internally on friendship removal so they cannot reappear after refriending. This cleanup trigger is the sole additional DELETE privilege on those three tables.

No push token collection or social notifications are needed for this slice. Sounds and haptics are local responses to posting, Bite and hall actions.

## Storage

Private bucket tray-photos. Derive the only bucket-relative key as `{owner_id}/{tray_id}.jpg`. Never accept an object path from a client. Apply RLS to storage.objects. No client SELECT, INSERT, UPDATE, DELETE, listing, signing, copy, move or upsert. The cleanup service may list scoped keys for verification. The upload operation alone may insert once into an empty reserved key for the authenticated owner. Validate 1080 × 1080 JPEG, at most 1 MB, with metadata removed. No overwrite, even by the owner. Only privacy-check and the authenticated delivery gate may read bytes for their scoped tasks. Only cleanup operations may remove objects through the Storage API. See privacy-rules.md for sequencing.

## Required pgTAP and integration tests

Test all four operations on every table above and Storage, plus each RPC, as anonymous, owner, friend, pending requester, stranger, former friend and both sides of a block. Assert permitted public projections separately from private columns. Test unrelated pair probes, endpoint mutation, concurrent accept/block, mixed hidden and visible IDs, arbitrary outfit keys, report spoofing and marker FK probes. Repeat after reporting and deletion. Exercise object replacement, stale URLs, failed cleanup and late decisions end to end. Test the real delivery gate as well as SQL policies.
