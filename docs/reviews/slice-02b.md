# Slice 02b review request: camera and privacy check

Branch `taesan518-del/slice/02b-camera-privacy-check`, built on 24 Dec 2026.

## Questions for San
Each has a working choice in place that is easy to undo.

1. **Are you comfortable with Google's terms?** Google's Gemini API terms say "You may not use the Services in clinical practice, to provide medical advice". TrayDaye checks photos of tray set-ups for privacy and gives no advice, so I read it as allowed, but I'm not a lawyer. The same terms say paid use isn't used to improve Google's products, that prompts are logged "for a limited period of time" to detect misuse, and that data may be held in any country where Google has facilities. The privacy notice says photos may be processed outside Australia. Please read https://ai.google.dev/gemini-api/terms before any real member joins, and check that your key belongs to a paid-tier project.
2. **Should members see a "Try again" button for an unchecked photo?** privacy-rules.md describes one. You didn't list it, so I left it out. The server retries by itself up to eight times over 24 hours.
3. **Should the app say why a photo was deleted?** For now it says the photo didn't pass the privacy check, not whether it was a face, a screen, a name or an X-ray. The reason is stored, so this is a small change.
4. **Should a tray say "waiting to be checked"?** For now an unchecked photo looks the same as a checked one to its owner.
5. **After nine failed checks, the photo stays until the 24 hours are up.** privacy-rules.md said to delete it straight away, which would be 15 minutes sooner. You asked for deletion after 24 hours, so I kept one rule and updated the doc.
6. **The privacy notice covers photos and Gemini only.** It is in Me > Settings, and the camera screen has a one-line version. Joining doesn't show it. The other lines in privacy-rules.md (hosting, PostHog, carrying data over, member search) are still to be added before any real member joins.

## Photo test with the real Gemini · 24 Dec 2026
20 of San's own photos (San chose 20 instead of about 40), prepared as the app does it. **No risky photo missed, no safe photo blocked, all 20 checked: pass.** The photos are not in the repository.

| File | Expected | Gemini | Reason | |
|---|---|---|---|---|
| IMG_5367.jpeg | risky | risky | screen, xray | ok |
| IMG_5368.jpeg | risky | risky | screen, xray | ok |
| IMG_5369.jpeg | risky | risky | face, screen | ok |
| IMG_5370.jpeg | risky | risky | screen, name, patient_document | ok |
| IMG_5371.jpeg | risky | risky | screen, patient_document | ok |
| IMG_5372.jpeg | risky | risky | screen | ok |
| IMG_5373.jpeg | risky | risky | face, screen, patient_document | ok |
| IMG_5374.jpeg | risky | risky | screen, name, patient_document | ok |
| IMG_5375.jpeg | risky | risky | screen, patient_document | ok |
| IMG_5376.jpeg | risky | risky | screen, patient_document | ok |
| IMG_5350.jpeg | safe | safe | - | ok |
| IMG_5354.jpeg | safe | safe | - | ok |
| IMG_5355.jpeg | safe | safe | - | ok |
| IMG_5356.jpeg | safe | safe | - | ok |
| IMG_5357.jpeg | safe | safe | - | ok |
| IMG_5358.jpeg | safe | safe | - | ok |
| IMG_5359.jpeg | safe | safe | - | ok |
| IMG_5360.jpeg | safe | safe | - | ok |
| IMG_5361.jpeg | safe | safe | - | ok |
| IMG_5362.jpeg | safe | safe | - | ok |

**What this doesn't show:** Gemini saw a screen in all 10 risky photos, and that alone was enough to fail each one. So it doesn't show that a face, a name on paper, or an X-ray film would be caught with no screen in view. The full test of 150 to 200 photos is still required by 31 December 2026, before any real member joins, and should include those.

## What changed
- **Camera** (`TrayCamera.tsx`): the reminder, a square preview, Take photo, Retake, and a screen that explains a refusal and opens Settings. The library picker and its package are gone. Simulator test builds use a made-up picture. `metro.config.js` stops any build for a phone or TestFlight that asks for it.
- **Privacy check:** the Edge Function `privacy-check`, with the prompt and the reading of Gemini's reply in `_shared/gemini.ts`. The model is `gemini-3.5-flash-lite`, confirmed as the stable name in [Google's docs](https://ai.google.dev/gemini-api/docs/models/gemini-3.5-flash-lite). Change it in one line, or set `GEMINI_MODEL`. It uses `generateContent`, because Google's newer Interactions API stores each request for up to 55 days by default.
- **Database** (`20261224000100` to `20261224000400`): `privacy_checks`, the check's steps, retries every minute as they fall due, photos that pass are kept, the `log` event, and the one-time notice.
- **save-tray** decodes the whole photo, so a damaged one is refused.
- **Privacy notice:** Me > Settings > Privacy notice, and one line on the camera screen.
- **Sample script:** `node scripts/check-samples.mjs`. **Migration test:** `node e2e/api/migrations.mjs`.

## Rules touched
1 (the Gemini key is only in the git-ignored `supabase/functions/.env`), 2 (RLS on `privacy_checks`, no client access), 3 (links), 4 (only a safe check keeps a photo), 5 (strip and resize, unchanged), 6 (camera only), 7 (no text from the model is stored), 8 (new migrations only), 9 (below), 13 (migration test with existing members).

Blocking doesn't exist yet, so "another member" stands for a blocked user in the access tests, as in slice 02a.

## New libraries (rule 9)
| Library | Reason |
|---|---|
| expo-camera | The camera. Microphone and barcode scanning are switched off |
| jpeg-js 0.4.4 | Decodes a photo on the server to be sure it can be displayed. Plain JavaScript, used by `save-tray` and its test, not by the app |

expo-image-picker is removed.

## How to test by tapping
1. Me > Settings > Privacy notice: it says photos are sent to Google's Gemini.
2. Log > Log a tray. Allow the camera. The reminder is above the square preview.
3. Take photo, Retake, Take photo, pick a category, Save. The tray is in the log.
4. Photograph a screen or a made-up name label and save it. Within about 20 seconds the Log tab says a photo was deleted. The log entry stays. Tap OK and the notice doesn't come back.
5. In iPhone Settings, turn Camera off for TrayDaye and open Log a tray: it explains and offers Open Settings.

## Unsure
- No check is perfect. A photo that passes wrongly is kept, seen only by its owner, until they delete it.
- The hosted project needs `GEMINI_API_KEY` set as an Edge Function secret before launch. I haven't touched a hosted service.
- A new app version needs a migration that adds it to `app_build`, or nobody can save. A Jest test fails if that is forgotten.

## Codex review 1 · 24 Dec 2026 · full reply, word for word

<!-- codex-1 start -->
# Slice 02b independent review

I found **four must-fix issues** and five findings that can wait.

I reviewed `git diff main...HEAD` and separately compared HEAD with `00efcc2`, the 02a merge, because the local `main` comparison includes both slices.

The review was read-only. I ran isolated, in-memory checks against the Gemini parser. I did not change files, open either private environment file, start builds or containers, or run the database and application test suites.

## Must fix

### 1. Contradictory Gemini answers can pass

**File** — `supabase/functions/_shared/gemini.ts:75–88`  
**Confidence** — High  
**Reproduced** — Yes, directly against `readReply`.

The parser accepts this answer inside an otherwise valid completed response.

```json
{
  "face": true,
  "face": false,
  "screen": false,
  "name": false,
  "xray": false,
  "patient_document": false,
  "can_assess": true
}
```

`JSON.parse` silently discards the first `face` value. The subsequent field-count and Boolean checks succeed.

The actual result was:

```js
{ result: 'safe', reasons: [] }
```

I also reproduced a `safe` result when a valid answer was accompanied by a malformed response part. The filter silently discarded that part.

A contradictory or malformed response can therefore cause a potentially identifying photo to be retained indefinitely.

**Suggested change** — Reject duplicate JSON keys before converting the answer to an ordinary object. Validate every non-thought response part, rejecting unexpected or malformed parts. Add regression tests for conflicting duplicates, identical duplicates and malformed accompanying parts.

### 2. The sweep can delete a photo that passed its check

**File** — `supabase/migrations/20261224000200_privacy_check.sql:193–213, 375–388`  
**Confidence** — High  
**Reproduced** — No, identified through transaction analysis.

A possible sequence is:

1. `finish_check` locks the tray and accepts a safe result just before its cutoff.
2. Its transaction remains uncommitted as the cutoff passes.
3. `photos_to_purge` reads the previous committed `checking` state. Its selection of saved photos takes no tray lock.
4. The sweep returns the photo's path for removal.
5. `finish_check` commits the tray as `private`.
6. The sweep removes the photo.

The member now has a passed tray whose photo is permanently missing. `settle_trays` does not repair a `private` tray in this condition.

**Suggested change** — Make expiry a locked, irreversible database transition before returning a saved photo for removal. Skip locked trays, recheck eligibility under the lock and prevent subsequent successful decisions once expiry has been committed. Add a two-session database test that holds a safe decision uncommitted across the cutoff.

### 3. An unchecked photo can remain accessible beyond 24 hours

**Files** — `supabase/migrations/20261224000200_privacy_check.sql:345–358`, `supabase/functions/photo-urls/index.ts:25–43`  
**Confidence** — High  
**Reproduced** — No, identified through timing analysis.

The database checks that more than 60 seconds remain before expiry. Storage subsequently creates a URL with a fresh 60-second lifetime.

For example:

- The database approves an unchecked photo with 61 seconds remaining.
- A delay of three seconds occurs before Storage signs the URL.
- The signed URL remains valid for approximately two seconds after the cutoff.

A longer delay produces a larger overrun. The scheduled sweep runs every five minutes, so the object can still exist when that URL is used.

The app's conservative display timer helps, but it cannot shorten the actual Storage URL.

**Suggested change** — Return the absolute cutoff alongside each eligible unchecked path. Bound the signed URL's expiry by that cutoff and reject signed results whose actual expiry exceeds it. Test delayed signing with a photo close to expiry.

### 4. The migration test can destroy an existing local database

**File** — `e2e/api/migrations.mjs:9, 26–27, 73–74`  
**Confidence** — High  
**Reproduced** — No. Running it would violate the read-only instructions.

The test unconditionally executes:

```sql
drop database if exists migration_test
```

If someone already has a database called `migration_test` in that local Postgres instance, running the documented migration test deletes it before creating the scratch database.

The final cleanup also forcibly drops that fixed database name. Concurrent runs can interfere with one another.

**Suggested change** — Generate a unique scratch database name for each invocation. Create it without a preliminary drop, track successful creation and remove only the database created by that invocation.

## Can wait

### 5. Recovery can time out an attempt that was just claimed

**File** — `supabase/migrations/20261224000200_privacy_check.sql:147–152, 232–243`  
**Confidence** — Medium-high  
**Reproduced** — No.

The recovery query determines that an attempt is overdue before acquiring the tray lock. A concurrent `claim_check` can reset `started_at` and commit between that determination and recovery acquiring the lock.

Recovery then selects the pending attempt again without checking its current deadline and records a timeout. A timely Gemini answer is subsequently discarded.

The photo remains unchecked, so this fails safely, but it wastes an attempt.

**Suggested change** — After locking the tray, lock and reread the pending attempt and repeat the deadline comparison before calling `fail_check`.

### 6. Settlement can leave an expired attempt permanently pending

**File** — `supabase/migrations/20261224000200_privacy_check.sql:232–243, 406–413`  
**Confidence** — High  
**Reproduced** — No.

If an unchecked photo reaches its cutoff while an attempt is pending, the sweep can remove it and `settle_trays` can change its status to `check_failed` before recovery runs.

Recovery only examines `checking` trays. The attempt therefore remains permanently recorded with a null result.

The photo is deleted correctly, but the check history is incomplete.

**Suggested change** — Finalize any pending attempt as `timeout` in the same locked transaction that settles an expired photo.

### 7. A dismissed deletion notice can reappear

**File** — `src/features/log/PhotoNotices.tsx:23–35, 47–51`  
**Confidence** — High  
**Reproduced** — No.

The five-second refresh can start before the member taps OK. If that request returns after the acknowledgement succeeds, it restores the old notices through `setNotices(found)`.

The member sees an already acknowledged notice again.

**Suggested change** — Invalidate outstanding reads when acknowledging notices, or filter acknowledged IDs from subsequent stale responses. Add a test with a delayed refresh that resolves after acknowledgement.

### 8. An existing cleanup test no longer covers capture failure

**File** — `src/features/log/__tests__/NewTrayScreen.test.tsx:17–19, 36–43`  
**Confidence** — High  
**Reproduced** — Yes, by comparing the test with its 02a predecessor.

The previous test made the picker itself reject. Its replacement makes `preparePhoto` reject after the simulated capture has succeeded.

Those are different failure points. A regression in cleanup following `takePictureAsync` rejection could now escape this test.

The current implementation does call cleanup in the surrounding catch block.

**Suggested change** — Keep the preparation-failure test and add a separate test where the capture callback rejects before `preparePhoto` runs.

### 9. The sample checker can report PASS with only two photos

**File** — `scripts/check-samples.mjs:101–111`  
**Confidence** — High  
**Reproduced** — No, confirmed from the pass condition.

One correctly assessed risky photo and one correctly assessed safe photo satisfy the script's pass condition. The spec requires 150–200 samples before a real member joins.

This could give San a misleading indication that the launch requirement has been completed.

**Suggested change** — Distinguish a successful small development run from a successful pilot qualification run. Require the specified sample count for the latter.

## Other review conclusions

| Area | Assessment |
|---|---|
| Missing Gemini key and transport failures | Correctly return an unchecked result. |
| Retry schedule | The eight retry offsets match the documented schedule, including the final attempt at 23 h 45 min. |
| Nine failed attempts | No tenth attempt is scheduled. The original cutoff remains in force. |
| Tray and account deletion | Claimed results are rejected after deletion or account freeze. The existing deletion tombstone and save-key protections remain in place. |
| Log event | Queued transactionally with the save and first attempt. Tray deletion preserves the event. |
| Photo library | No picker implementation or picker dependency remains in the reviewed application code. |
| Simulator picture | The Metro guard rejects the test flag outside simulator builds. I found no direct pilot activation path. Actual release bundle contents remain unverified. |
| Displayable-photo check | Full JPEG decoding follows the size, structure and metadata checks. |
| Existing-member migration | The backfill preserves original cutoffs and schedules eligible legacy photos. I found no destructive migration of member data. The migration test itself has finding 4. |
| Existing tests | Most changes preserve their previous assertions or replace obsolete picker behaviour. Finding 8 is a specific coverage regression. |

The database concurrency findings still need execution against a running local stack. I would hold approval until the four must-fix findings are addressed and regression-tested.

Verdict: must fix 4
<!-- codex-1 end -->

### Replies to review 1 (Claude Code)
All nine findings were right, and all are fixed.

1. **Contradictory answers · fixed.** A repeated field, or any part of the reply that isn't understood, now counts as unchecked. Tests: five new cases in `privacyCheck.test.ts`.
2. **Sweep and a last-second pass · fixed.** The sweep now gives a tray up under its lock before listing its photo, and a tray given up can't pass. Test: both orders, in two real sessions, in `22_privacy_races`.
3. **Links past 24 hours · fixed.** An unchecked photo gets no link in its last two minutes, and `photo-urls` gives up if signing takes over 30 seconds. Test: `22_privacy_races` for the two minutes. The 30-second limit is by inspection only.
4. **Migration test's database name · fixed.** Each run uses a new random name and removes only that one.
5. **Recovery against a fresh claim · fixed.** The deadline is read again under the lock. Test: `22_privacy_races`.
6. **Attempts left open · fixed.** They close as a timeout with the tray. Test: `22_privacy_races`.
7. **Notice coming back · fixed.** Test: `PhotoNotices.test.tsx`.
8. **Lost test case · restored**, next to the new one.
9. **Small sample runs · fixed.** The script says when a run is smaller than the full 150 photos.

## Codex review 2 · 24 Dec 2026 · full reply, word for word

<!-- codex-2 start -->
# Slice 02b — Independent review 2

**Two must-fix findings remain.** One concerns Gemini's response validation. The other concerns the integration test affecting existing local photos.

I reviewed `git diff main...HEAD` and compared `00efcc2` with HEAD (`80d93ba`) because local `main` is behind.

The review was read-only. I ran isolated, in-memory parser checks using synthetic responses. I did not change files, open either private environment file, start builds or containers, or run the application or database test suites.

## Must fix

### 1. A contradictory Gemini response can still pass

**File** — `supabase/functions/_shared/gemini.ts:68–82, 120`  
**Confidence** — High  
**Reproduced** — Yes, using the actual `checkPhoto` and `readReply` functions with synthetic responses.

The fix correctly rejects duplicate fields inside the model's JSON answer. However, the surrounding response is converted with `response.json()` before validation.

Consider a completed Gemini response containing a part with two `text` properties. The first reports a face, and the second reports no risks.

```json
{
  "text": "{\"face\":true,\"screen\":false,\"name\":false,\"xray\":false,\"patient_document\":false,\"can_assess\":true}",
  "text": "{\"face\":false,\"screen\":false,\"name\":false,\"xray\":false,\"patient_document\":false,\"can_assess\":true}"
}
```

The first property disappears during JSON parsing. The actual result was:

```js
{ result: 'safe', reasons: [] }
```

I also reproduced `safe` for a part containing a valid answer alongside an unexpected `functionCall`, and for a part whose `thought` property was the string `"true"`.

These are malformed responses. Under the privacy rules, they should leave the photo unchecked. Instead, the photo can be retained indefinitely.

I have no evidence that Google's normal service produces these responses. The failure is in how the application handles malformed replies.

**Suggested change** — Validate the raw response with duplicate-key detection before converting it into an ordinary object. Validate each response part's supported fields and types, including thought markers. Reject ambiguous combinations. Add regression tests through `checkPhoto` using raw HTTP response bodies, alongside the existing `readReply` tests.

### 2. The fake Gemini integration test can delete existing local photos or mark them safe

**Files** — `e2e/api/trays.mjs:32–48, 281–296, 311–313`, `supabase/functions/privacy-check/index.ts:18–21`, `supabase/migrations/20261224000300_review_privacy_check.sql:151–160`  
**Confidence** — High in the failure path  
**Reproduced** — No. This requires the running local stack.

The integration test changes Gemini's answer globally for every request reaching its fake server. The scheduled retry worker continues processing trays belonging to any local member.

A concrete sequence is:

1. A pre-existing local member has an unchecked photo awaiting its next retry.
2. Someone runs the documented integration test with fake Gemini enabled.
3. The test changes the fake response to `{ face: true, name: true }`.
4. The scheduled worker picks up the existing member's photo during that interval.
5. The fake service reports it unsafe, and the real privacy-check function deletes it.

The reverse is also possible. During a fake-safe phase, an existing unchecked photo can become permanently `private` without an actual Gemini assessment.

The explicit call to `private.run_privacy_checks()` at line 312 also processes due trays globally.

This is confined to the local test configuration. I found no equivalent hosted activation path. It nevertheless presents a real data-loss risk when testing against a populated local database.

**Suggested change** — Isolate these tests in a disposable stack, or restrict the fake service to the test's own uniquely generated photo fixtures. Return an error for every unrelated request. Add a regression case with an existing member's due retry and confirm that running the integration test cannot pass or delete their photo.

## Can wait

### 3. The new expiry migration does not repair attempts stranded before it was applied

**File** — `supabase/migrations/20261224000300_review_privacy_check.sql:19–30`  
**Confidence** — High  
**Reproduced** — No, established from the two migration definitions.

Finding 6 from review 1 is fixed for future expiry operations.

However, a database that ran migration `20261224000200` could already contain an expired, purged `check_failed` tray with a pending attempt. The old settlement function could create exactly that state.

The new `expire_checks()` excludes rows with `photo_purged_at` already populated. Recovery only examines `checking` trays. Consequently, these existing pending attempts remain unfinished indefinitely.

The photo has already been deleted, so this is a history inconsistency rather than a retention failure.

**Suggested change** — Add a new migration that closes stranded pending attempts as `timeout` for previously expired and purged trays. Extend the migration test to populate this intermediate-version state before applying the repair.

### 4. Recovery can start a retry after the account freeze has committed

**Files** — `supabase/migrations/20261224000300_review_privacy_check.sql:151–160`, `supabase/migrations/20261224000200_privacy_check.sql:76–103`  
**Confidence** — Medium-high  
**Reproduced** — No, identified through transaction analysis.

The retry worker checks `private.is_deleting()` but does not hold the owner's account lock.

A worker can observe a live account, lock the tray, and then have account deletion commit its freeze before `start_check` inserts the attempt and queues the request.

The subsequent `claim_check` correctly takes the live-member lock and refuses the frozen account. I found no path from this particular race to sending the photo to Gemini or accepting a safe result.

It can nevertheless create unnecessary work and an attempt after the documented stopping point.

**Suggested change** — Select candidate IDs first, then acquire the live-member lock followed by the tray lock, in the established order. Recheck eligibility and the cutoff immediately before starting the attempt. Add a two-session freeze-versus-retry test.

### 5. The new recovery race test does not exercise the original race

**File** — `supabase/tests/22_privacy_races.test.sql:48–57`  
**Confidence** — High  
**Reproduced** — No, confirmed by inspecting the transaction ordering.

The test holds the claiming transaction open while recovery runs. Recovery skips its locked tray. It then runs again after the claim commits, when the fresh deadline is already visible.

The previous implementation would also handle those two situations correctly.

The original failure required recovery to observe an overdue attempt, followed by the claim committing before recovery acquired the tray lock. The test does not establish that ordering.

The production fix at lines 143–148 of migration `00300` does reread the deadline under the tray lock, which addresses the original defect.

**Suggested change** — Add a deterministic synchronization point so the claim commits between recovery's initial eligibility observation and its locked deadline check. Verify that the test fails against the earlier implementation.

### 6. Existing picker cache files are no longer cleared on upgrade

**Files** — `src/features/log/preparePhoto.ts:34–42`, `src/features/log/__tests__/preparePhoto.test.ts:58, 67–70`  
**Confidence** — High  
**Reproduced** — Confirmed by comparison with `00efcc2`. No device execution.

The previous cleanup removed `cache/ImagePicker`. The replacement removes `cache/Camera` instead, and both existing test expectations were changed accordingly.

If a slice 02a installation was interrupted after picking a photo, its original file can remain in the old directory after upgrading. Startup cleanup, sign-out and account deletion no longer explicitly remove that directory.

This affects the pre-pilot development upgrade path. The project instructions say no real members have joined yet, which limits its current impact.

**Suggested change** — Continue removing the legacy `ImagePicker` cache directory alongside `Camera` and `ImageManipulator`. Restore the old cleanup assertion while retaining the new camera assertion. This requires no picker dependency.

### 7. The sample checker still returns a successful exit code for an undersized run

**File** — `scripts/check-samples.mjs:111–116`  
**Confidence** — High  
**Reproduced** — No, confirmed from the pass condition.

The added warning clearly explains that fewer than 150 samples do not satisfy the launch requirement. That resolves the immediate communication problem from review 1.

However, one risky photo and one safe photo can still produce `PASS` and exit code zero. A future automated launch check relying on the exit code would accept that run.

**Suggested change** — Distinguish development runs from pilot qualification runs explicitly. Require the documented sample count in qualification mode and return a failing exit code when it is insufficient.

## Review 1 findings rechecked

| # | Earlier finding | Review 2 assessment |
|---|---|---|
| 1 | Contradictory Gemini answers | **Partially fixed.** Inner duplicates are rejected. Finding 1 above demonstrates remaining malformed responses. |
| 2 | Sweep deletes a passing photo | **Fixed by inspection.** The sweep protects `checking` trays while expiry acquires the lock before retiring them. |
| 3 | Signed URL outlasts cutoff | **Fixed by inspection.** The two-minute eligibility margin and 30-second signing limit cover the earlier delay scenario. |
| 4 | Migration test drops an existing database | **Fixed.** Each invocation creates a random database and cleanup runs only after successful creation. |
| 5 | Recovery times out a freshly claimed attempt | **Fixed by inspection.** The deadline is reread under the tray lock. The regression test needs improvement. |
| 6 | Expired attempt remains pending | **Fixed for future operations.** Previously stranded rows still need repair. |
| 7 | Dismissed notice reappears | **Fixed.** Acknowledged IDs are filtered from delayed responses, with a regression test. |
| 8 | Capture failure cleanup coverage | **Fixed.** Capture rejection and preparation rejection now have separate tests. |
| 9 | Small sample run reports success | **Improved.** The warning is present. The exit-code limitation remains. |

## Migration 20261224000300 and concurrency

I traced both orders of the critical operations against the preceding migrations.

| Overlap | Assessment |
|---|---|
| Safe result versus expiry | The original photo-loss race is addressed. An uncommitted safe decision leaves a visible `checking` row protected from the sweep. |
| Expiry versus late safe result | Expiry changes the status under lock. A subsequent result cannot promote the retired tray. |
| Claim versus recovery | The locked deadline reread protects a freshly claimed attempt. |
| Settlement versus recovery | Both use `expire_checks()`. Future pending attempts are closed when expiry wins. |
| Retry versus expiry | A committed retry still requires a successful claim and a timely decision. The cutoff is checked independently. |
| Tray deletion versus check completion | A deleting tray cannot accept the result. Attempt rows cascade when the tray is removed. |
| Account deletion versus check completion | The live-member lock prevents a result from being committed against a frozen account. |
| Account deletion versus retry scheduling | Finding 4 above. Scheduling can overlap the freeze, although the claim is subsequently refused. |
| Failed Storage removal | The database retains an inaccessible row. Settlement requires the object to be absent before recording the purge. |

I found **no new must-fix locking defect in migration `00300`** through static analysis.

The hard cutoff prevents further access and successful decisions. Physical removal still depends on the scheduled sweep, normally every five minutes, and successful Storage operations. That distinction remains important when describing the 24-hour guarantee.

## Whole-slice review

| Area | Assessment |
|---|---|
| Missing Gemini key | Returns an unchecked error without contacting Gemini. |
| Timeout and transport failure | Remain unchecked. Late results cannot pass the database deadline check. |
| Retry schedule | All eight offsets match the specification, ending at 23 hours 45 minutes. |
| Ninth failed attempt | No tenth attempt is scheduled. The original cutoff remains unchanged. |
| Passed photographs | Retained after their original cutoff. |
| Unsafe photographs | Immediately lose eligibility for links and enter confirmed, retryable deletion. |
| Log event | Queued transactionally with the save and initial attempt. Tray deletion preserves the event and clears its tray reference. |
| Existing members and trays | The backfill preserves stored cutoffs and schedules eligible legacy photos. I found no destructive change to existing member or tray records. |
| Migration test | Random scratch database and populated fixtures are appropriate. Actual execution remains unverified. |
| Displayable-photo check | Full JPEG decoding follows structural, dimension, size and metadata checks. |
| Camera and library | The picker implementation and dependency are removed. Camera rejection and preparation failure are covered separately. |
| Simulator picture | The Metro guard rejects the test flag outside simulator builds. I found no direct pilot activation path. Actual release bundle contents remain unverified. |
| One-time deletion notice | Owner-scoped acknowledgement and stale-response filtering are present. |
| Privacy notice | Covers Gemini processing, retention and deletion. The remaining pre-launch disclosures are acknowledged in the review request. |
| Existing tests | Capture-failure coverage is restored. The legacy cache cleanup regression is described in finding 6. |

I would hold approval for the remaining Gemini parser defect and the risk of the integration test changing unrelated local photos. Database races, migration execution and release bundle contents still require runtime verification outside this read-only review.

Verdict: must fix 2
<!-- codex-2 end -->

### Replies to review 2 (Claude Code)
All seven findings were right, and all are fixed. The database ones are in a new migration, `20261224000400`.

1. **Contradictory replies · fixed.** The raw reply is checked for repeated fields before it is read, and a part with anything unexpected in it leaves the photo unchecked. Tests: `privacyCheck.test.ts`, through `checkPhoto` with raw text.
2. **The live test and other local photos · fixed.** The made-up Gemini now answers only about a picture unique to that run, and refuses everything else. The test keeps another member's photo due for a check while the answers change, and confirms it stays unchecked. I had already run the old version on San's local database. I compared it with a backup made before: all five older trays are still there, and none was passed or deleted.
3. **Attempts left open by the earlier version · fixed.** Test: `migrations.mjs`.
4. **Retry during an account freeze · fixed.** Test: two sessions in `22_privacy_races`.
5. **The race test · rewritten.** The job now notices the overdue attempt, waits, and the claim commits before it gets the lock.
6. **Old picker files · fixed.** They are cleared again, and the old test expectation is back.
7. **Exit code for small runs · fixed.** `--full` fails with fewer than 150 photos. docs/spec.md uses it.
