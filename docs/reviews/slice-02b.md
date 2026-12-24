# Slice 02b review request: camera and privacy check

Branch `taesan518-del/slice/02b-camera-privacy-check`, built on 24 Dec 2026.

## Questions for San
San answered on 24 Dec 2026, after testing on an iPhone.

1. **Google's terms: still to do before launch.** The Gemini project is on Tier 1, which is paid. **San still needs to read https://ai.google.dev/gemini-api/terms before any real member joins.** They say "You may not use the Services in clinical practice, to provide medical advice". They also say paid use isn't used to improve Google's products, that prompts are logged "for a limited period of time" to detect misuse, and that data may be held in any country where Google has facilities.
2. **"Try again" button:** no.
3. **Saying why a photo was deleted:** yes, in friendly words. Built.
4. **A label while a photo waits:** yes, "Checking photo". Built.
5. **After nine failed checks:** keeping the photo until the 24 hours are up is fine.
6. **The rest of the privacy notice:** written in slice 03.

7. **Retake:** the new photo goes in the same entry, keeping its date and time, and the tray counts once. Built.
   - A retake also keeps the entry's category, so there is nothing to pick.
   - Tapping Retake no longer dismisses the notice. It goes when the new photo is saved, or when the member taps OK.

## Photo test with the real Gemini · 24 Dec 2026
20 of San's own photos (San chose 20 instead of about 40), prepared as the app does it. **No risky photo missed, no safe photo blocked, all 20 checked: pass.** The photos are not in the repository. It was run again on the final code, after the fixes to reviews 5 to 7, with no risky photo missed and no safe photo blocked.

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
- **Database** (`20261224000100` to `20261224001000`): `privacy_checks`, the check's steps, retries every minute as they fall due, photos that pass are kept, the `log` event, and the one-time notice.
- **save-tray** reads the photo to its last pixel, so a damaged one is refused. A small reader of our own (`_shared/jpegScan.ts`) does this for ordinary JPEGs, because fully decoding one could pass the Edge Function's 2 second processor limit. jpeg-js handles any other kind. The test compares the two on damaged photos.
- **Deleting** a tray or account begins only when none of its photos can be on their way to Gemini, 20 seconds at most. The time left is read again as the photo is sent.
- **Privacy notice:** Me > Settings > Privacy notice, and one line on the camera screen.
- **Sample script:** `node scripts/check-samples.mjs`. **Migration test:** `node e2e/api/migrations.mjs`.

- **After San's iPhone test:**
  - A calendar day shows its latest photo that is still there. The grey square appears only when none is left, and the number still counts every tray.
  - A deleted photo says what was spotted, and offers Retake.
  - **Retake** puts the new photo in the same entry (migration `20261224000800`, `24_retake`). The new photo is a new tray row with a full check of its own. It takes over the entry's date, category, time and log event only when it is saved, in one transaction. Cancelling changes nothing.
  - A waiting photo has a "Checking photo" label. An open tray or day refreshes itself until the check is over, which also closes finding 6 of Codex's third review.

## Check results on the final code · 24 Dec 2026
| Check | Result |
|---|---|
| `npm run typecheck`, `npm run lint` | pass |
| `npm test` | pass, 230 tests |
| `supabase test db` | pass, 914 tests |
| `node e2e/api/migrations.mjs` | pass: 10 new migrations on a database with members and trays |
| `node e2e/api/trays.mjs` | pass, 102 checks with a made-up Gemini. The functions' log has four processor time warnings over three runs (the soft limit), and no request was cut off. Two runs on the way here failed one check each. Both faults were in the test: it counted a half-sent file, and it had the made-up Gemini fail a photo it then expected to keep. One run before the Retake change failed two checks, because a scheduled retry fell due while the made-up Gemini was saying "safe". The test now keeps that retry out of the way. An earlier run failed because fully decoding photos passed the Edge Function's processor limit, which is now fixed |
| `maestro test e2e/` | pass, 7 of 7 flows, including the new `retake_a_tray.yaml` (iPhone 18 Pro simulator, Release build). Failure 1, before the fixes to review 6: the Mac was overloaded and Maestro's driver did not start, so no flow ran. Failure 2, on the final build: 6 of 7 passed, and `log_a_tray.yaml` gave up waiting for a screen that appeared just after, on a Mac so busy that typing ten letters took 27 seconds. It passed when run again by itself |
| 20 real photos | pass: 0 of 10 risky missed, 0 of 10 safe blocked |

`e2e/api/smoke.sh` is optional and was not run.

## Rules touched
1 (the Gemini key is only in the git-ignored `supabase/functions/.env`), 2 (RLS on `privacy_checks`, no client access), 3 (links), 4 (only a safe check keeps a photo), 5 (strip and resize, unchanged), 6 (camera only), 7 (no text from the model is stored), 8 (new migrations only), 9 (below), 13 (migration test with existing members).

Blocking doesn't exist yet, so "another member" stands for a blocked user in the access tests, as in slice 02a.

## New libraries (rule 9)
| Library | Reason |
|---|---|
| expo-camera | The camera. Microphone and barcode scanning are switched off |
| jpeg-js 0.4.4 | Decodes the less common kinds of JPEG on the server, to be sure they can be displayed. Plain JavaScript, used by `save-tray` and its test, not by the app |

expo-image-picker is removed.

## How to test by tapping
1. Me > Settings > Privacy notice: it says photos are sent to Google's Gemini.
2. Log > Log a tray. Allow the camera. The reminder is above the square preview.
3. Take photo, Retake, Take photo, pick a category, Save. The tray is in the log.
4. Photograph a screen or a made-up name label and save it. Within about 20 seconds the Log tab says what was spotted and offers Retake. The log entry stays. Tap Retake, then go back: nothing has changed. Tap Retake again, photograph the tray and save. Total trays is the same, and the entry has the new photo. For another one, tap OK and the notice doesn't come back.
5. In iPhone Settings, turn Camera off for TrayDaye and open Log a tray: it explains and offers Open Settings.

## Unsure
- No check is perfect. A photo that passes wrongly is kept, seen only by its owner, until they delete it.
- What is left to do before real members join is in docs/before-launch.md.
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

## Codex review 3 · 24 Dec 2026 · full reply, word for word

<!-- codex-3 start -->
# Slice 02b — Independent review 3

**Two must-fix findings remain.** One allows contradictory Gemini responses to pass. The other allows a photo to be sent to Gemini after deletion has completed.

I reviewed `git diff main...HEAD` and compared `00efcc2...HEAD` because local `main` is behind. The reviewed HEAD is `b1b20a6`.

I ran isolated, in-memory checks against the actual parser and privacy-check handler with synthetic inputs. I changed no files, opened neither private environment file, and started no builds, containers or test suites.

## Must fix

### 1. A contradictory Gemini response can still pass

**File** — `supabase/functions/_shared/gemini.ts:91–105, 144–146`  
**Confidence** — High  
**Reproduced** — Yes, through `checkPhoto` with synthetic HTTP responses.

The duplicate-field detection now works at both JSON layers. However, validation of the surrounding Gemini response remains incomplete.

I supplied a completed candidate containing a valid all-clear answer alongside contradictory response metadata.

| Additional response content | Actual result |
|---|---|
| Top-level `error: { code: 503, message: "unavailable" }` | `safe` |
| Candidate `safetyRatings: [{ blocked: true }]` | `safe` |
| Candidate content with `role: "user"` | `safe` |
| Malformed `promptFeedback` containing a safety refusal inside an array | `safe` |
| A response part with `thoughtSignature: { face: true }` | `safe` |

For example, this response passes.

```json
{
  "error": { "code": 503, "message": "unavailable" },
  "candidates": [{
    "finishReason": "STOP",
    "content": {
      "role": "model",
      "parts": [{
        "text": "{\"face\":false,\"screen\":false,\"name\":false,\"xray\":false,\"patient_document\":false,\"can_assess\":true}"
      }]
    }
  }]
}
```

The actual result was:

```js
{ result: 'safe', reasons: [] }
```

`finish_check` accepts that result and makes the photo permanently `private`.

I have no evidence that Google's normal service produces such contradictions. The defect concerns the required handling of malformed or ambiguous replies under `docs/privacy-rules.md:73–78`.

**Suggested change** — Validate the complete response structure relevant to the decision. Reject explicit errors, blocked ratings, malformed feedback, unexpected content roles and incorrectly typed supported fields. Continue accepting legitimate informational metadata. Add raw-response regression cases through `checkPhoto` for each case above.

### 2. A claimed photo can be sent to Gemini after deletion completes

**Files** — `supabase/functions/privacy-check/index.ts:28–50`, `supabase/functions/delete-tray/index.ts:21–33`, `supabase/functions/delete-account/index.ts:91–114`  
**Confidence** — High in the execution path  
**Reproduced** — Yes, with the actual privacy-check handler and mocked Storage, database and network operations. The database interleaving was reviewed statically.

A concrete sequence is:

1. `claim_check` confirms a live account and tray, returns the path and releases its transaction locks.
2. The Edge Function downloads the photo.
3. The owner deletes the tray or account. Storage removal and database deletion complete successfully.
4. The suspended privacy-check worker resumes with the downloaded bytes.
5. It sends the deleted photo to Gemini.
6. `finish_check` correctly refuses the result, but the external transmission has already happened.

I paused the handler while it was obtaining the downloaded photo's bytes, simulated completed deletion, then resumed it. The mocked outgoing Gemini request occurred after deletion. The handler returned HTTP 200.

No real image or network request was used.

The same gap exists when a delayed download crosses the check deadline or the 24-hour cutoff.

This matters under `docs/privacy-rules.md:134–141`, which requires deletion to account for in-flight work and prevent completion after the freeze.

**Suggested change** — Coordinate external dispatch with deletion. Revalidate the live owner, tray, pending claim and deadline immediately before dispatch. Use a bounded in-flight operation record so deletion cannot confirm completion while a worker still has authority to transmit the photo. Ensure abandoned operations expire safely. Add integration tests that pause after download and complete tray deletion, account deletion and expiry before releasing the worker.

A second eligibility query alone would narrow the race without eliminating it.

## Can wait

### 3. Migration `00400` can queue a retry after the cutoff while waiting for a lock

**File** — `supabase/migrations/20261224000400_review_privacy_retries.sql:50–56`  
**Confidence** — High  
**Reproduced** — No, identified through transaction analysis.

The retry eligibility check uses `clock_timestamp()` in the `WHERE` clause of the locking query.

Consider a retry selected with one second remaining. Another transaction already holds the tray lock without changing its contents, such as a repeated save looking up the existing tray.

The recovery query evaluates eligibility and waits for the lock. The other transaction releases it after the cutoff. Since the tuple has not changed, the original eligibility evaluation can stand. Recovery then calls `start_check`.

`claim_check` independently checks the cutoff, so this particular race cannot produce a successful late decision. It can create a late attempt and unnecessary work.

**Suggested change** — Acquire the tray lock first, then perform a separate eligibility check using the current clock immediately before `start_check`. Add a two-session test that holds an unchanged tray lock across the cutoff.

### 4. Recovery can stall unrelated attempts and delay expiry

**Files** — `supabase/migrations/20261224000400_review_privacy_retries.sql:24–56`, `supabase/migrations/20261224000300_review_privacy_check.sql:19–30, 60–63`  
**Confidence** — High for the blocking behaviour  
**Reproduced** — No, identified through transaction analysis.

Migration `00400` replaces the earlier `SKIP LOCKED` recovery queries with blocking row locks.

For example:

1. Recovery expires several trays, holding their row locks until its transaction finishes.
2. It encounters an overdue attempt whose tray is locked by another transaction.
3. Recovery waits at line 32.
4. Other due retries cannot start through that invocation.
5. A concurrent sweep skips the expired rows locked by recovery and can still see their previous committed `checking` status.

This can delay cleanup and waste retry opportunities across unrelated accounts. The independent access cutoff still applies, and normal short transactions should limit the effect.

**Suggested change** — Restore nonblocking acquisition for unrelated recovery work while retaining the subsequent deadline reread. Keep the account-before-tray order for retries. Consider processing expiry separately so its committed decisions cannot be delayed by retry contention.

### 5. The fake Gemini test still consumes other local members' retries

**Files** — `e2e/api/trays.mjs:32–43, 298–320, 334`, `supabase/functions/privacy-check/index.ts:18–21, 35–50`  
**Confidence** — High  
**Reproduced** — No. The new integration test itself expects three recorded errors for the unrelated fixture.

The previous direct fake-safe and fake-unsafe defect is fixed. However, the fake service still receives other local members' photos and returns HTTP 503 for them.

Suppose an existing local member's ninth attempt becomes due while the fake service is active. The test configuration consumes that final opportunity with a synthetic error. Returning to real Gemini afterwards does not schedule another attempt. The normal expiry policy eventually removes the unchecked photo.

This is confined to local testing. The photo follows the documented unchecked-photo policy, so I have classified this as a test-isolation issue.

**Suggested change** — Run the integration test against a disposable stack, or isolate scheduling and dispatch to test-owned fixtures. Verify that an unrelated tray's attempt count, next retry and status remain unchanged throughout the test.

### 6. An open tray screen can show an outdated privacy result

**Files** — `app/(tabs)/log/tray/[id].tsx:23–43`, `src/features/log/TrayPhoto.tsx:24–35`, `src/features/log/usePhotoLinks.ts:50–58`  
**Confidence** — High  
**Reproduced** — No, identified from the component lifecycle.

A member opens a tray while its status is `checking`. Gemini subsequently finds a face, and the server deletes the photo.

The displayed link eventually disappears as required, but the screen retains its original tray metadata. The link renewal receives an empty response and stops. The screen can show the generic unavailable message instead of the confirmed deletion explanation until the member leaves and returns.

A similar stale-status problem can hide a subsequently passed photo once its original cutoff is reached.

**Suggested change** — Refresh tray metadata when an expected photo link disappears, when returning to the foreground, and after a pending check changes state. Add a component test that transitions from `checking` to `blocked` without navigating away.

## Previous findings rechecked

### Review 1

| # | Finding | Review 3 assessment |
|---|---|---|
| 1 | Contradictory Gemini answers | Original examples fixed. Further malformed responses remain in finding 1. |
| 2 | Sweep deletes a passing photo | Fixed by inspection. Locked expiry protects the pending safe decision. |
| 3 | Signed URL outlasts cutoff | Fixed by inspection. The two-minute margin and 30-second signing limit remain in place. |
| 4 | Migration test drops an existing database | Fixed. Random scratch name and cleanup after successful creation. |
| 5 | Recovery expires a fresh claim | Fixed. Deadline is reread under the tray lock. |
| 6 | Expired attempt remains pending | Fixed for new expiries and repaired for existing stranded attempts. |
| 7 | Dismissed notice returns | Fixed. Delayed responses filter acknowledged IDs. |
| 8 | Capture failure test weakened | Fixed. Separate capture and preparation rejection cases remain. |
| 9 | Undersized sample run passes | Fixed for qualification through `--full`. |

### Review 2

| # | Finding | Review 3 assessment |
|---|---|---|
| 1 | Duplicate outer fields and malformed response parts | Original cases fixed and independently reproduced as rejected. Finding 1 covers remaining cases. |
| 2 | Fake Gemini passes or deletes unrelated local photos | Direct false decisions fixed. Retry interference remains in finding 5. |
| 3 | Previously stranded attempts | Fixed by `00400:4–6`, with a populated migration fixture. |
| 4 | Retry starts after account freeze | Fixed by the live-member lock before retry scheduling. |
| 5 | Recovery race test misses the original ordering | Improved. The new test holds an uncommitted claim while recovery observes the previous deadline and waits. |
| 6 | Legacy picker cache survives cleanup | Fixed. Both Camera and ImagePicker directories are cleared and tested. |
| 7 | Small qualification run exits successfully | Fixed. `--full` requires at least 150 photos. |

## Migration and concurrency assessment

| Overlapping operations | Assessment |
|---|---|
| `claim_check` and duplicate claims | The pending attempt can be claimed once. |
| `claim_check` and timeout recovery | The fresh deadline is reread under lock. |
| `finish_check` and expiry | The deadline is checked under lock. A retired tray cannot subsequently pass. |
| Safe decision and `photos_to_purge` | The earlier photo-loss race remains fixed. |
| `settle_trays` and pending expiry | Expiry closes the pending attempt before settlement records confirmed absence. |
| Retry and account freeze | The live-member lock prevents scheduling against a committed freeze. |
| Retry and cutoff | Finding 3. A late scheduled attempt is still refused at claim. |
| Tray deletion and check completion | Database results are rejected after deletion begins. External dispatch remains exposed to finding 2. |
| Account deletion and check completion | Frozen accounts cannot accept results. External dispatch remains exposed to finding 2. |
| Failed Storage removal | Settlement still requires confirmed absence. The inaccessible row remains available for cleanup. |
| Recovery and unrelated locked trays | Finding 4. Blocking can delay other work. |

The retry offsets remain correct at **1 minute, 5 minutes, 15 minutes, 1 hour, 3 hours, 6 hours, 12 hours and 23 hours 45 minutes** after saving. The ninth failed attempt schedules no tenth attempt. The original cutoff remains unchanged.

The 24-hour access cutoff is enforced independently of the scheduler. Physical Storage removal still depends on the scheduled sweep, normally every five minutes, and successful Storage operations.

## Whole-slice assessment

| Area | Assessment |
|---|---|
| Existing members and trays | No destructive member-data change found in the four new migrations. Existing cutoffs are preserved. |
| Migration `00400` repair | Correctly closes pending attempts attached to trays that have already left `checking`. |
| Migration test | Covers existing members, trays, stored objects, sign-up events, an unfinished upload and a stranded attempt. Execution remains unverified. |
| Missing Gemini key | Returns an unchecked error without contacting Gemini. |
| Transport errors and timeouts | Remain unchecked. Late database decisions cannot pass. |
| Passed photos | Retained beyond their original cutoff. |
| Unsafe photos | Lose eligibility for new links and enter immediate, retryable deletion. |
| Log event | Queued atomically with the save and first attempt. Tray deletion preserves the event and clears its tray reference. |
| Displayable-photo check | Full JPEG decoding follows size, structure and metadata validation. |
| Camera | Camera-only capture, permission handling, retake and temporary-file cleanup are present. |
| Photo library | Picker implementation, dependency and application activation path are gone. |
| Simulator picture | Metro rejects the test flag outside simulator builds. I found no direct pilot activation path. Actual release bundle contents remain unverified. |
| One-time notice | Owner-scoped acknowledgement and stale-response filtering are present. |
| Privacy notice | Covers Gemini, retention, deletion and possible overseas processing. The documented pre-launch additions remain outstanding. |
| Existing tests | I found no remaining weakened assertion for retained behaviour. Obsolete picker tests were removed alongside the picker. Camera rejection and legacy cleanup coverage are restored. |

I would hold approval for the Gemini response validation and the deletion-versus-external-dispatch race. Database execution, populated migration execution and release bundle verification remain unperformed under the read-only review restrictions.

Verdict: must fix 2
<!-- codex-3 end -->

### Replies to review 3 (Claude Code)
Codex's verdict was "must fix 2". San then allowed a fourth review, below, which covers these fixes. The new migration is `20261224000500`.

1. **Contradictory replies · fixed.** A reply with an error, a blocked or unreadable safety rating, unreadable prompt feedback, a role other than `model`, or an unexpected signature now leaves the photo unchecked. Every example in the finding is a test in `privacyCheck.test.ts`.
2. **A photo sent after deletion · fixed.** `privacy-check` asks the database (`start_send`) just before it sends. That refuses once deletion has begun. Otherwise it records that the photo is being sent, and deletion isn't confirmed until that is over. Tests: `23_sending`, and a real deletion during a slow check in `trays.mjs`.
3. **A retry that waits past the cutoff · fixed.** It reads the clock again once it has the lock.
4. **Recovery can wait for another tray's lock · not fixed, can wait.** It can delay other retries and clean-up for a moment. No photo is shown for longer, because links have their own cutoff.
5. **The live test uses up retries of other local trays · not fixed, can wait.** It affects local test data only. Don't run `trays.mjs` while a local tray you care about is waiting for its check.
6. **An open tray screen can show an old result · fixed later the same day**, after San's iPhone test. Tests: `TrayScreen.test.tsx`.

## Codex review 4 · 24 Dec 2026 · full reply, word for word
San approved this extra review.

<!-- codex-4 start -->
# TrayDaye slice 02b — Independent review 4

**Two must-fix findings remain.** Gemini can still return a contradictory response that passes, and a photo can be dispatched to Gemini after deletion begins.

I reviewed HEAD `8b22cc6` against `main`, `00efcc2` and `b1b20a6`. Local `main` is behind, so I used `00efcc2` to isolate this slice.

I ran isolated, in-memory checks using the actual TypeScript implementations and synthetic data. I changed no files, opened neither private environment file, and started no builds, containers or test suites.

## Must fix

### 1. Contradictory Gemini responses can still pass

**File** — `supabase/functions/_shared/gemini.ts:89–110`  
**Confidence** — High  
**Reproduced** — Yes, through `checkPhoto` with synthetic HTTP responses.

All five examples from review 3 now correctly return an error. However, the parser still accepts explicit contradictions in surrounding response fields.

I supplied an otherwise valid all-clear answer with each of these additions.

| Additional response content | Actual result |
|---|---|
| `promptFeedback: { blockReasonMessage: "Prompt was blocked for safety" }` | `safe` |
| Candidate `finishMessage: "Response blocked for safety"` | `safe` |
| Candidate `safetyRatings: [{ blocked: null }]` | `safe` |

The first two contain an explicit refusal alongside the all-clear answer. The third contains an unreadable blocking decision that line 91 converts to `false` through nullish coalescing.

In each case the actual result was:

```js
{ result: 'safe', reasons: [] }
```

Migration `20261224000600_photo_reasons.sql:39–59` accepts that result and permanently retains the photograph.

I have no evidence that Google's normal service produces these combinations. The problem is the requirement to leave malformed or ambiguous responses unchecked.

**Suggested change** — Reject unexpected refusal and diagnostic fields when accepting a successful response. Validate `blocked` as a boolean whenever present, including explicit nulls. Define the permitted decision-bearing response structure and add raw-response regression cases through `checkPhoto`.

### 2. Gemini dispatch can still begin after the deletion freeze

**Files**

- `supabase/functions/privacy-check/index.ts:30–45`
- `supabase/migrations/20261224000500_review_sending.sql:22–40`
- `supabase/functions/delete-tray/index.ts:21–35`
- `supabase/functions/delete-account/index.ts:91–108`

**Confidence** — High in the execution path  
**Reproduced** — Yes, with the actual `send` implementation and mocked database and network operations. The database interleaving was reviewed statically.

The new sending record fixes the original review 3 scenario where deletion completed while the worker was still downloading the photo. It also makes deletion wait for ordinary in-flight requests.

A smaller gap remains between authorization and actual dispatch.

1. The worker downloads the photo.
2. `start_send` authorizes it, records `sending_until` and commits.
3. Before the RPC response reaches the worker, the owner deletes the tray or account.
4. The deletion transaction commits its freeze and can remove the Storage object.
5. The worker receives the earlier authorization and starts the Gemini request.
6. Deletion waits for `end_send` before confirming completion.

My mocked execution produced this ordering:

```text
start_send
deletion committed during RPC response
fetch while frozen=true
end_send
```

The distinction matters because `docs/privacy-rules.md:134–141` requires both that nothing is sent after deletion begins and that deletion is not confirmed during transmission. The implementation protects the second condition but leaves the first exposed.

The existing `23_sending` tests cover deletion before authorization and deletion during an authorized send. The integration test starts deletion after the fake Gemini server has received the request. Neither exercises the gap above.

**Suggested change** — Serialize the deletion freeze with actual dispatch. A deletion request should prevent new send reservations and drain or cancel existing reservations before committing the freeze. Keep the bounded expiry for abandoned workers. Add a regression test that delays delivery of a successful `start_send` response while tray deletion or account deletion runs.

## Can wait

### 3. The new JPEG scanner accepts damaged photographs that the full decoder refuses

**Files** — `supabase/functions/_shared/jpegScan.ts:78–90, 152`, `supabase/functions/_shared/drawable.ts:11–14`  
**Confidence** — High  
**Reproduced** — Yes, using synthetic 1080 × 1080 JPEGs and the installed `jpeg-js` decoder.

`readsToEnd` returns success once it has consumed the expected number of picture blocks. It does not validate the complete scan header or everything that follows the final block.

I generated a valid JPEG, stripped its metadata, and separately introduced three kinds of damage.

| Photograph | `isCleanPhoto` | `readsToEnd` | Full decoder |
|---|---|---|---|
| Original | Pass | Pass | Pass |
| Invalid additional scan before EOI | Pass | Pass | Reject |
| Malformed quantization segment before EOI | Pass | Pass | Reject |
| Incorrect scan-header length with an additional byte | Pass | Pass | Reject |

All three damaged files pass the new fast path and bypass `decodes`.

The current randomized comparison test did not establish equivalence with full decoding. It misses these deterministic cases.

This is a regression in the displayable-photo guarantee. I have classified it as can wait because I did not establish that it prevents ordinary camera logging or bypasses Gemini.

**Suggested change** — Validate scan-header lengths and fields, component uniqueness, completion of entropy-coded data, and the final marker. Reject unexpected subsequent segments or delegate unsupported structures to the full decoder. Add the three deterministic regression cases while retaining the existing randomized test.

### 4. Slow connections can prevent an open screen from ever showing the updated result

**Files** — `src/features/log/useFreshTrays.ts:21–32`, `app/(tabs)/log/tray/[id].tsx:25–45`, `app/(tabs)/log/day/[date].tsx:22–44`  
**Confidence** — High  
**Reproduced** — No, identified through the effect lifecycle.

The refresh timer is scheduled when a request starts. Every subsequent refresh increments `attempt`, which cleans up the preceding fetch and causes its result to be ignored.

For example, a member opens a checking tray on a connection where each metadata request takes six seconds.

- At five seconds, the next refresh begins.
- At six seconds, the preceding response arrives but is discarded.
- At ten seconds, the next refresh supersedes the second request.
- The same sequence continues.

Even if Gemini has already deleted the photo, the member can remain looking at “Checking photo” indefinitely.

The new tests exercise fast successful responses and immediate failures. They do not cover slow successful responses.

**Suggested change** — Schedule the next refresh after the current request settles, or permit only one active metadata request at a time. Preserve cancellation on navigation and account changes. Test with successful responses delayed beyond five seconds.

### 5. The calendar can select a photograph that cannot receive a link

**Files** — `supabase/migrations/20261224000600_photo_reasons.sql:73–80`, `supabase/migrations/20261224000300_review_privacy_check.sql:109–115`  
**Confidence** — High  
**Reproduced** — No, identified through comparison of the SQL predicates.

Suppose a day contains two trays.

- The earlier photograph passed its privacy check.
- The latest photograph remains unchecked with 90 seconds until expiry.

`my_log` treats the latest photograph as available because its cutoff is still in the future. `viewable_photos` correctly refuses to issue a link because fewer than two minutes remain.

The calendar displays a grey square even though the earlier passed photograph is available.

**Suggested change** — Make calendar selection use the same eligibility margin as `viewable_photos`. Preserve the count of both trays. Add a calendar regression case with a passed photograph and a newer unchecked photograph 119 seconds from expiry.

### 6. The populated migration test partially restores a fixture before checking preservation

**File** — `e2e/api/migrations.mjs:64–78`  
**Confidence** — High  
**Reproduced** — No, identified by inspection.

Before migration `00600`, the test creates an unsafe attempt for tray 5 and changes its status to `blocked`. After checking the backfilled reasons, it deletes that attempt and manually restores the tray to `check_failed`.

Consequently, the final preservation checks cannot establish that migration `00600` preserved that tray's original blocked status, pending schedule or check history. A future migration that accidentally changes those fields could escape detection.

The production migration itself appears to preserve them.

**Suggested change** — Use a separate blocked fixture, retain it through the final assertions, and verify its status, coded reasons, check history and purge eligibility. Keep the two original retry fixtures unchanged.

## Earlier findings rechecked

### Review 1

| # | Finding | Review 4 assessment |
|---|---|---|
| 1 | Contradictory Gemini answers | Original cases fixed. Further cases remain in finding 1. |
| 2 | Sweep deletes a passing photo | Fixed by inspection. Locked expiry protects the pending decision. |
| 3 | Signed URL outlasts cutoff | Fixed. The two-minute margin and 30-second signing limit remain. |
| 4 | Migration test drops an existing database | Fixed. Random scratch name and cleanup only after creation succeeds. |
| 5 | Recovery expires a fresh claim | Fixed. Recovery rereads the deadline under the tray lock. |
| 6 | Expired attempt remains pending | Fixed for new expiries and repaired for previously stranded attempts. |
| 7 | Dismissed notice returns | Fixed. Acknowledged IDs are filtered from delayed responses. |
| 8 | Capture failure coverage weakened | Fixed. Capture and preparation failures have separate tests. |
| 9 | Undersized sample run passes | Fixed for qualification through `--full`. |

### Review 2

| # | Finding | Review 4 assessment |
|---|---|---|
| 1 | Duplicate fields and malformed reply parts | Original cases fixed. Finding 1 covers remaining response validation. |
| 2 | Fake Gemini passes or deletes unrelated photos | Direct false decisions fixed through run-specific photo matching. |
| 3 | Previously stranded attempts | Fixed by migration `00400:4–6`. |
| 4 | Retry during account freeze | Fixed by the live-member lock and subsequent eligibility check. |
| 5 | Recovery race test misses the original ordering | Fixed. The two-session test exercises the uncommitted claim. |
| 6 | Legacy picker cache survives cleanup | Fixed. Camera and ImagePicker directories are cleared and tested. |
| 7 | Small qualification run exits successfully | Fixed. `--full` requires at least 150 photographs. |

### Review 3

| # | Finding | Review 4 assessment |
|---|---|---|
| 1 | Contradictory Gemini responses | All five original examples independently reproduced as rejected. Further contradictions remain in finding 1. |
| 2 | Dispatch after completed deletion | Original delayed-download scenario fixed. Dispatch after the freeze remains possible in finding 2. |
| 3 | Retry waits past cutoff | Fixed. Migration `00500:156–161` checks the clock after acquiring the lock. |
| 6 | Open screen retains an old result | Fixed on ordinary connections. Slow-response starvation remains in finding 4. |

I have omitted the two findings San already accepted as able to wait.

## Concurrency, retention and deletion

| Overlapping operations | Assessment |
|---|---|
| Duplicate `claim_check` calls | Only one can claim the pending attempt. |
| Claim and timeout recovery | The deadline is reread under lock. |
| `finish_check` and expiry | A retired attempt cannot subsequently pass. |
| Safe decision and `photos_to_purge` | The earlier photo-loss race remains fixed. |
| `settle_trays` and pending expiry | Expiry closes the attempt before settlement records confirmed absence. |
| Retry and account freeze | Live-account locking prevents a retry after a committed freeze. |
| Retry and cutoff | Post-lock clock check is present. |
| `start_send` and duplicate authorization | Only the first authorization succeeds. |
| `start_send` after deletion begins | Refused by the database. |
| Previously authorized dispatch and deletion | Finding 2. |
| `end_send` and repeated completion | Idempotent. |
| Worker disappears during transmission | The bounded sending record prevents permanent deletion blockage. |
| Failed Storage removal | The inaccessible row remains available for cleanup. |
| Account deletion | Waits for sending records before Auth deletion. |

The retry offsets remain correct at **1 minute, 5 minutes, 15 minutes, 1 hour, 3 hours, 6 hours, 12 hours and 23 hours 45 minutes** after saving.

The ninth failure schedules no tenth attempt. The original cutoff remains unchanged. Missing keys, transport errors and timeouts remain unchecked.

Access ends independently of the recovery job. Physical removal still depends on the five-minute sweep and successful Storage operations. Passed photographs survive their original cutoff.

## Whole-slice assessment

| Area | Assessment |
|---|---|
| Existing members and trays | No destructive production migration found across `00100`–`00600`. |
| Migration `00600` | Backfills coded reasons and preserves owner-scoped access. |
| Populated migration test | Useful coverage, with the limitation in finding 6. |
| Log event | Queued transactionally with saving and attempt creation. Tray deletion preserves the event and clears its tray reference. |
| Displayable-photo check | New fast path has the regression in finding 3. |
| Camera | Camera-only capture, permissions, preparation and temporary-file cleanup are present. |
| Library picker | Implementation, dependency and activation path are gone. Legacy cache cleanup remains. |
| Simulator picture | Metro rejects the test flag outside simulator builds. No direct pilot activation path found. Release bundle contents remain unverified. |
| Calendar | Correct fallback after confirmed deletion, subject to finding 5. |
| Deletion reasons | Derived from fixed codes. Raw Gemini text is not exposed. |
| Retake | Opens a new camera entry with the previous category and day. The original entry remains counted. |
| Checking label | Present on tray and day screens. Refresh limitation in finding 4. |
| One-time notice | Owner-scoped acknowledgement, delayed-response filtering and individual Retake handling are present. |
| Privacy notice | Covers Gemini processing, retention, deletion and possible overseas processing. The remaining pre-launch disclosures are acknowledged. |
| Existing tests | No weakened assertion found for retained behaviour. Obsolete picker coverage was replaced with camera coverage. |

The review request's results table still reports five migrations, although the branch now contains six. I did not independently execute the populated migration test, pgTAP, Maestro, application builds or release-bundle verification under the read-only restrictions.

I would hold approval for the remaining Gemini response-validation defect and the dispatch-after-freeze race.

Verdict: must fix 2
<!-- codex-4 end -->

### Replies to review 4 (Claude Code)
**Codex's verdict is "must fix 2".** Both are fixed below, with tests, but Codex hasn't reviewed these fixes, so it hasn't approved the final code. The new migration is `20261224000700`.

1. **Contradictory replies · fixed.** The reply is now read against a list of the only fields a plain answer has. Anything else, such as a refusal in words, a rating with no clear decision or a field that is new to us, leaves the photo unchecked. If Google adds a field, checks fail safely and the function's log says `bad_reply` until the field is listed. Tests: `privacyCheck.test.ts`.
2. **A photo sent just after deletion begins · fixed.** Deletion can't begin while a photo may be on its way to Gemini. The database refuses it, and the delete functions ask again until the sending is over. While an account waits, its other photos can't start. Tests: `23_sending`, and a real deletion during a slow check in `trays.mjs`. The cost: a tray stays visible to its owner for those few seconds instead of being hidden at once.
3. **Damaged photos the new scanner accepted · fixed.** Anything unusual after the picture data goes to the full decoder, and a scan header of the wrong length is refused. Codex's three examples are tests in `drawable.test.ts`.
4. **Slow connections · fixed.** The next refresh waits for the last one to finish. Test: `TrayScreen.test.tsx`.
5. **A calendar photo with no link · fixed.** The calendar uses the same two-minute margin as the links. Test: `17_my_log`.
6. **The migration test · fixed.** A separate blocked tray stays as it is until the end, and its reason, history and removal are checked.

## Codex review 5 · 24 Dec 2026 · full reply, word for word
San approved this review, and one more if it found a must-fix.

<!-- codex-5 start -->
# TrayDaye slice 02b — Independent review 5

**Three must-fix findings remain.** One concerns Gemini response validation, one concerns dispatch after deletion, and one concerns deleting an entry that has been retaken on another device.

I reviewed HEAD `0923e10` against `main`, `00efcc2` and review 4’s `8b22cc6`. Local `main` is behind, so I used `00efcc2` to isolate this slice.

I ran isolated, in-memory checks with the actual TypeScript implementations and synthetic inputs. I changed no files, opened neither private environment file, and started no builds, containers or test suites.

## Must fix

### 1. Gemini can still pass a malformed or contradictory response

**File** — `supabase/functions/_shared/gemini.ts:92–95, 107–117`  
**Confidence** — High  
**Reproduced** — Yes, through `checkPhoto` with synthetic HTTP responses.

All three examples from review 4 now correctly return an error. However, the new field allowlist stops at the individual safety-rating objects.

I supplied an otherwise valid all-clear answer with each of these additions.

| Additional response content | Actual result |
|---|---|
| Candidate `safetyRatings: [{ blockReason: "SAFETY" }]` | `safe` |
| Prompt `safetyRatings: [{ blocked: false, blockReasonMessage: "Prompt blocked" }]` | `safe` |
| Candidate `safetyRatings: [{}]` | `safe` |

`isBlocked` accepts any object whose `blocked` property is absent or explicitly false. It does not validate the remaining fields or require a readable rating.

The first two examples contain an explicit indication of blocking. The third is an empty, unreadable rating. All three can reach `finish_check` as `safe`, permanently retaining the photograph.

I have no evidence that Google's normal service produces these combinations. They demonstrate that the malformed-response requirement in `docs/privacy-rules.md:78` remains incompletely enforced.

**Suggested change** — Validate individual rating objects against their expected structure, including permitted fields and value types. Reject unfamiliar decision-bearing fields, empty ratings and contradictory information. Preserve support for legitimate ratings where Google omits a false `blocked` value. Add raw-response regression tests through `checkPhoto`.

### 2. A suspended worker can still dispatch a photograph after deletion begins

**Files**

- `supabase/functions/privacy-check/index.ts:30–45`
- `supabase/functions/_shared/gemini.ts:153–162`
- `supabase/migrations/20261224000700_review_dispatch.sql:60–65, 79–83, 108–114`

**Confidence** — High in the execution path, lower in its frequency  
**Reproduced** — Yes, with the actual `send` and `checkPhoto` implementations, a simulated clock and mocked database and network operations. The database interleaving was reviewed statically.

Migration `00700` fixes the ordinary race from review 4. Deletion now waits while the database considers the photograph in transit.

A remaining gap exists between calculating the time left and actually starting the HTTP request.

1. `start_send` returns 600 milliseconds remaining. The database protects the photograph for 1,600 milliseconds.
2. `send` calculates `timeoutMs = 600` and passes its minimum-time check.
3. The worker is suspended for 1,800 milliseconds before starting the request.
4. The database hold expires. Tray or account deletion can begin.
5. The worker resumes and starts a new HTTP request using the previously calculated timeout.

My simulated execution produced:

```text
dispatch: 1800
holdUntil: 1600
aborted: false
```

`AbortSignal.timeout` starts its countdown when it is created. It does not account for the time spent suspended since the database authorization.

The eventual verdict will be rejected, but the photograph has already been dispatched.

**Suggested change** — Prepare the complete request before obtaining dispatch authorization. Carry an absolute deadline through to the dispatch code and recheck it immediately before `fetch`. Add a suspension regression test. If the requirement is an absolute guarantee against dispatch after deletion begins, the sending and deletion protocol also needs coordination that cannot expire independently while a worker can still resume and send.

### 3. Deleting a retaken entry can report success while keeping its new photograph and log entry

**Files**

- `supabase/migrations/20261224000800_retake.sql:139–155`
- `supabase/migrations/20261224000700_review_dispatch.sql:79–91`
- `supabase/functions/delete-tray/index.ts:21–32`
- `app/(tabs)/log/tray/[id].tsx:53–69`

**Confidence** — High  
**Reproduced** — No. Confirmed by tracing the transaction ordering and deletion responses.

Consider one member using two devices.

1. Both devices have the same entry open, with its original ID `A`.
2. Device 1 saves a Retake. `finish_tray` creates the replacement `B`, moves the log event to it and marks `A` as deleting.
3. Device 2 confirms deletion using `A`.
4. If `A` has already been settled, `begin_tray_deletion` returns null and the Edge Function immediately answers `deleted`.
5. If `A` still exists, the function deletes and verifies only `A`, then answers `deleted`.

In both cases, `B` remains in the log and its photograph can pass its privacy check and be retained indefinitely.

The member explicitly confirmed deletion of the photo **and the log entry**. The app confirms success even though the same entry survives.

The reverse ordering is handled correctly. `24_retake` proves that deletion beginning first prevents a later retake. `18_tray_races` covers two concurrent retakes. Neither covers a deletion targeting the original ID after the replacement wins.

**Suggested change** — Give the logical log entry a stable, owner-scoped identity independent of its photograph versions. Alternatively, retain an owner-scoped replacement mapping that allows deletion to resolve the current version under lock, including after settlement. A stale deletion must either delete the current entry or explicitly report that it changed and require reconfirmation.

Add database concurrency and Edge Function tests for both orderings, including settlement before the stale deletion arrives and multiple successive retakes.

## Can wait

### 4. The JPEG scanner still accepts a damaged photograph rejected by the full decoder

**Files**

- `supabase/functions/_shared/jpegScan.ts:45–50`
- `supabase/functions/_shared/drawable.ts:11–14`

**Confidence** — High  
**Reproduced** — Yes, using generated 1080 × 1080 JPEGs and the actual scanner and `jpeg-js` decoder.

The three damaged-image examples from review 4 are fixed.

I found another case. The scanner treats every nonzero quantization-table precision as a 16-bit table. JPEG permits precision values zero and one.

I changed the first quantization table to precision two, expanded its payload accordingly and adjusted its segment length.

| Check | Result |
|---|---|
| Correct dimensions and stripped metadata | Accepted |
| `readsToEnd` | `true` |
| Full decoder | `DQT: invalid table spec` |

I reproduced this at JPEG qualities 60, 61 and 62.

The fast path therefore accepts a photograph that the full decoder refuses. A damaged Retake can replace the previous entry's notice with an unusable photograph and start a privacy check.

I found no evidence that this bypasses Gemini or the retention cutoff, so I classify it as Can wait under San's criteria.

**Suggested change** — Reject unsupported quantization-table precision values before advancing through the table. Add this example to `drawable.test.ts`.

### 5. A losing Retake can leave the member retrying an operation that cannot succeed

**Files**

- `supabase/migrations/20261224000800_retake.sql:139–145`
- `supabase/functions/save-tray/index.ts:95–114`
- `app/(tabs)/log/new.tsx:95–105`

**Confidence** — High  
**Reproduced** — No. Static review.

If another device deletes or successfully retakes the original entry during upload, `finish_tray` correctly returns false. The Edge Function abandons the losing upload and returns HTTP 500.

The app consequently displays the unconfirmed-save message and offers Save again, even though the server already knows this retake cannot succeed. The next reservation can finally return `not_retakeable`.

The entry remains protected and the losing photograph is removed. The issue is the misleading first response.

**Suggested change** — Return an explicit terminal result when `finish_tray` determines that the original entry is gone or superseded. Map it to `RETAKE_GONE` after cleanup.

## Review 4 findings rechecked

| Review 4 finding | Review 5 assessment |
|---|---|
| 1. Contradictory Gemini responses | All three previous examples fixed. Nested rating validation remains incomplete. |
| 2. Dispatch after deletion begins | Ordinary authorization-response race fixed. Worker suspension remains a gap. |
| 3. Damaged JPEGs | Previous examples fixed. Another malformed quantization table passes. |
| 4. Slow screen refresh | Fixed. Refresh scheduling now waits for completed loads. |
| 5. Calendar choosing an unavailable photograph | Fixed. Calendar selection uses the same two-minute eligibility margin. |
| 6. Migration fixture restoration | Fixed. A separate blocked fixture remains intact for preservation and history checks. |

## Retake assessment

Apart from findings 3 and 5, the replacement transaction is sound by inspection.

| Requirement | Assessment |
|---|---|
| Original date, time and category | Preserved from the locked original entry. |
| Tray counted once | Both status changes occur in one transaction. |
| Cancellation | Leaves the original entry and notice unchanged. |
| New privacy check | Fresh tray ID, storage path, claim and attempt history. |
| Independent 24-hour cutoff | Calculated from the replacement save. |
| Retry schedule | Based on the replacement cutoff, independent of the original `saved_at`. |
| Previous safe or unsafe result | Cannot transfer to the replacement. |
| Late original check | Cannot update the replacement's ID. |
| Original log event | Reassigned transactionally, preserving event ID, log ID and occurrence time. |
| Lost save response | The same save key resolves to the saved replacement. |
| Replay of original save | Prevented by `deleted_saves`. |
| Another member's entry | Owner checks are present at reservation and completion. |
| Two competing retakes | Original-row locking permits one winner. |
| Deletion wins first | Replacement refused. |
| Retake wins first | **Must fix 3.** |
| Sweep and passed photographs | Separate paths and status checks protect the replacement. |

I found no additional route for a retaken photograph to inherit a successful check, reset its attempts without another explicit retake, duplicate its log event or revive an entry after deletion has already won.

## Whole-slice assessment

- **Retention:** Passed photographs survive their original cutoff. Missing keys, transport failures and timeouts remain unchecked. Access ends independently of the sweep. Physical removal still depends on the scheduled sweep and successful Storage operations.
- **Account deletion:** The account lock, sending hold, retry loop and freeze checks address ordinary concurrent operation. Finding 2 remains relevant.
- **Migrations:** No destructive production migration found across `00100`–`00800`. The populated migration test now includes retakes of existing entries.
- **Camera and privacy:** Camera-only capture, square preparation, metadata stripping, temporary-file cleanup, coded deletion reasons and owner-only access remain present.
- **Scope:** I found no new sharing path, gallery picker, open sign-up implementation or member search in this slice.

## Existing tests

**I found no weakened assertion for retained behaviour.**

The former picker tests were removed with the picker implementation. Camera capture and cleanup have replacement coverage. The notice test changed to reflect San's requirement that starting Retake must leave the notice intact. Future-date coverage remains in a separate test.

The new Retake tests cover substantial lifecycle and concurrency behaviour. The most important missing regression is deletion targeting an entry that has already been replaced.

I did not independently execute Jest, pgTAP, Maestro, the live integration tests, the populated migration test or release-build verification under the read-only restrictions.

Verdict: must fix 3
<!-- codex-5 end -->

### Replies to review 5 (Claude Code)
**Codex's verdict is "must fix 3".** All five findings are fixed, with tests. The new migration is `20261224000900`.

1. **Gemini ratings · fixed.** The whole reply is now checked against its exact shape at every level, including each rating, the usage counts, the version and the ID. A rating needs a category and a low probability, and nothing it doesn't know. The accepted shape was compared with real replies. Tests: `privacyCheck.test.ts`, through `checkPhoto`, with Codex's three examples and 18 more.
2. **A paused worker · fixed.** The request is now ready before permission is asked. The deadline is a fixed moment, read again after the request's own timer is set and right before sending, on two clocks, because one can stand still while a machine is paused. The database also holds deletion off for five seconds after that deadline instead of one. Tests: a pause after the go-ahead, a pause while the timer is set, and `23_sending`. **What is left:** a pause of more than five seconds between two neighbouring instructions. Even then the timer has already run out when the connection is made. An absolute promise would mean refusing a deletion for minutes whenever a worker crashes, so we don't make one.
3. **Deleting a retaken entry by its old ID · fixed.** `private.replaced_trays` remembers which tray replaced which, and nothing else. `begin_tray_deletion` finds the newest version under its lock, looking again if a retake got in first. `delete-tray` answers `deleted` only when no version of the entry has a row or a photo left (`entry_leftovers`). Tests: `24_retake` (after the old row is gone, after several retakes, with an earlier photo still stored, and by another member), `18_tray_races` (both orders), and `trays.mjs` through the real function.
4. **JPEG tables · fixed.** Unknown kinds of table are refused. Codex's example is a test. As a one-off check, every possible change to every single byte of a small photo was tried on both the scanner and the full decoder. They disagreed only on the nine bytes that start a section, which the scanner now checks too.
5. **A retake that lost · fixed.** `save-tray` now answers `not_retakeable` at once, so the app says so instead of offering Save again. Test: two retakes at once in `trays.mjs`.

## Codex review 6 · 24 Dec 2026 · full reply, word for word
The last review San approved for this slice.

<!-- codex-6 start -->
# TrayDaye slice 02b — Independent review 6

**Three must-fix findings remain.** The previous five examples are addressed, but I found further gaps in Gemini validation, deletion during a Retake upload, and local photo retention following an unconfirmed save.

I reviewed HEAD `5c268b9` against `main` and `00efcc2`, using the latter to isolate this slice because local `main` is behind. I also compared the changes since review 5 at `0923e10`.

I changed no files, opened neither private environment file and started no builds, containers or test suites. I ran isolated, in-memory checks using the actual TypeScript implementations and synthetic inputs.

## Must fix

### 1. Contradictory numeric safety ratings can still pass Gemini validation

**File** — `supabase/functions/_shared/gemini.ts:94–114`  
**Confidence** — High in the implementation, uncertain about occurrence in production  
**Reproduced** — Yes, through `checkPhoto` with synthetic HTTP responses.

All three malformed ratings from review 5 now correctly return an error.

However, `probabilityScore` and `severityScore` accept any finite number. I supplied an otherwise valid all-clear answer with a `HARM_CATEGORY_HARASSMENT` rating and `probability: "NEGLIGIBLE"`.

| Additional rating field | Candidate result | Prompt result |
|---|---|---|
| `probabilityScore: 1` | `safe` | `safe` |
| `probabilityScore: -2` | `safe` | `safe` |
| `severityScore: 42` | `safe` | `safe` |

The first contradicts the negligible probability. The second is an impossible probability. The third is accepted without any corresponding severity classification.

These responses can reach `finish_check` as safe, permanently retaining the photograph.

I have no evidence that Google's normal service produces these combinations. The problem is that malformed or contradictory decision-bearing information still passes the validation required by `docs/privacy-rules.md`.

**Suggested change** — Validate the permitted score ranges and consistency with their classifications. Reject score combinations whose meaning cannot be established. Add regression tests through `checkPhoto` for both candidate and prompt ratings, retaining coverage for legitimate low ratings.

### 2. Deletion can report success while a Retake photograph is still stored or uploading

**Files**

- `supabase/migrations/20261224000800_retake.sql:66–90`
- `supabase/migrations/20261224000900_review_retake.sql:38–100`
- `supabase/functions/delete-tray/index.ts:25–36`
- `supabase/migrations/20261223000400_refuse_late_photos.sql:19–23`
- `supabase/tests/24_retake.test.sql:133–140`

**Confidence** — High  
**Reproduced** — No. Confirmed by tracing the database and Storage operations.

The replacement mapping fixes deletion by an old ID **after a Retake has been saved**. It does not cover a Retake that is still uploading.

Consider this ordering.

1. Entry `A` has had its original photograph deleted.
2. Device 1 reserves replacement `B`, with `retake_of = A`.
3. The new photograph is stored at `B`'s path. The worker pauses before `finish_tray`.
4. Device 2 deletes entry `A`.
5. `begin_tray_deletion` marks `A` as deleting.
6. `entry_leftovers` considers `A` and completed replacements only. There is no mapping for `B` yet.
7. The function settles `A` and returns `deleted`, although `B`'s photograph remains in Storage.

The same issue applies if the upload completes after deletion is confirmed. The Storage trigger still accepts it because `B` remains `uploading`.

When the worker resumes, `finish_tray` correctly refuses the replacement. Normally the subsequent abandonment removes its photograph. If the worker disappears, cleanup depends on reservation expiry and the sweep.

I found no way for this ordering to revive the entry or publish the photograph. The defect is **confirming deletion while an associated photograph remains or can still arrive**.

The existing `24_retake` test manually abandons the losing reservation. It does not establish that deletion itself closes the upload or waits for removal.

**Suggested change** — Make entry deletion close outstanding Retake reservations for every version of the entry, using consistent locking with reservation and completion. Include their paths in deletion reconciliation until absence is confirmed. Prevent new reservations from slipping in during deletion.

Add concurrency tests covering an already-stored replacement, an unfinished upload, a disappearing worker and deletion by an earlier ID during a subsequent Retake.

### 3. An unconfirmed save can leave an unchecked photograph visible beyond 24 hours

**File** — `app/(tabs)/log/new.tsx:47–51, 89–122`  
**Confidence** — High  
**Reproduced** — Yes, in an isolated rendering of the actual screen implementation with mocked hooks, a lost save response and a simulated 25-hour clock advance. Device behaviour was not independently tested.

A concrete scenario:

1. A member saves a Retake.
2. The server commits the replacement, but the response is lost.
3. Gemini has no key, fails or times out throughout the retry period.
4. The screen enters its unconfirmed state, retaining the base64 photograph in component state.
5. The member leaves that screen mounted and returns more than 24 hours later.

The server can have removed the photograph correctly. The screen still renders its original local copy and offers Save again.

My isolated reproduction continued to return both the preview's base64 data URI and the Save again button after 25 hours.

The same issue applies if Gemini identified patient information and removed the photograph shortly after the original save.

`cachePolicy="none"` prevents image caching but does not clear the base64 string held by React. The signed-URL expiry mechanism does not apply to this preview.

**Suggested change** — Give uncertain saves a bounded local lifetime and reconcile them through the existing save key without requiring indefinite retention of the photograph. Clear the preview when the server confirms completion, deletion or rejection, and enforce an absolute expiry on foregrounding and while mounted. After expiry, resolve the existing save before allowing a new capture to create another entry.

Add a lost-response regression covering an unsafe outcome, an unchecked outcome and a subsequent return after the cutoff.

## Can wait

### 4. The old-ID deletion mapping does not cover Retakes completed before migration 00900

**File** — `supabase/migrations/20261224000900_review_retake.sql:6–35`  
**Confidence** — High in the migration behaviour  
**Reproduced** — No. Static review.

The migration creates an empty `private.replaced_trays` table and installs a trigger for future replacements.

If a Retake completed under migration `00800`, its original ID is not automatically connected to the replacement when `00900` runs. A stale deletion using that original ID can still report success without removing the replacement.

The populated migration test performs its Retakes after all migrations have been applied, so it does not cover this transition.

Given the explicit rule that no real member joins before open sign-up, this can wait provided no real member data exists from the intermediate implementation.

**Suggested change** — Document that limitation and verify whether any existing hosted test entries require reconciliation. Include a fixture between migrations `00800` and `00900` to establish the upgrade behaviour. Avoid inferring replacement relationships from dates or categories alone.

## Review 5 findings rechecked

| Finding | Review 6 assessment |
|---|---|
| 1. Nested Gemini safety ratings | All three previous examples fixed and independently reproduced as errors. Numeric validation remains incomplete in finding 1. |
| 2. Worker paused before sending | Previous suspension scenario fixed. Remaining risk reasonable for this pilot. |
| 3. Deletion using an earlier tray ID | Fixed for completed replacements recorded by the new trigger, including successive replacements. Outstanding uploads remain a separate gap in finding 2. |
| 4. Invalid JPEG quantization precision | Fixed. Independently reproduced rejection of the precision-two example. |
| 5. Losing Retake offers an impossible retry | Fixed for ordinary successful cleanup. `not_retakeable` is mapped to `RETAKE_GONE`. |

### Judgment on the remaining dispatch risk

**I would accept the remaining suspension risk for a 100-person pilot.**

The revised implementation prepares the request before authorization, counts elapsed time from before the database request, uses both clocks, creates the abort timer and checks the remaining time immediately before dispatch. The database now provides five additional seconds of protection.

I reproduced the previous 600-millisecond authorization followed by a simulated 1,800-millisecond pause. The revised implementation returned `not_sent` and made zero HTTP requests.

There remains a narrow interval between the final clock check and the actual network operation. An abort timer becoming due during suspension does not itself guarantee that the runtime processes the abort before dispatch.

The additional database margin, bounded request lifetime, deletion coordination and rejection of late results make this a reasonable documented residual risk at the proposed scale. I would keep the qualification in the privacy documentation and avoid promising an absolute guarantee.

## Retake assessment

| Requirement or race | Assessment |
|---|---|
| Original date, time and category | Preserved from the original entry. |
| Tray counted once | Both status changes occur in one transaction. |
| Cancel before saving | Original entry and notice remain unchanged. |
| Fresh privacy check | New ID, object path, claim and attempt history. |
| Inherited safe result | No path found. |
| Independent 24-hour cutoff | Calculated from replacement save time. |
| Retry timing | Calculated from the replacement cutoff, independently of the original `saved_at`. |
| Late original verdict | Cannot update the replacement. |
| Original log event | Reassigned transactionally, retaining its event ID, log ID and occurrence time. |
| Lost server response | Repeating the same save key resolves the committed replacement. Local preview retention remains a problem. |
| Replay of an earlier save | `deleted_saves` prevents recreation. |
| Another member's entry | Owner checks present at reservation, completion and deletion. |
| Two competing Retakes | Original-row locking allows one winner. |
| Deletion wins before completion | Replacement cannot become a saved entry. Outstanding photo cleanup has finding 2. |
| Retake wins before deletion | New mapping resolves the latest completed version. |
| Multiple successive Retakes | Mapping redirects earlier IDs to the latest version. |
| Sweep versus a passing check | Existing `checking` protection and expiry locking remain sound by inspection. |
| Passed replacement past its cutoff | Kept. |

The database design for the replacement itself is sound by inspection. I found no additional way to inherit a verdict, duplicate the log event, change another member's entry or recreate an entry whose deletion has committed.

## Whole-slice assessment

- **Privacy lifecycle.** Missing keys, transport failures and timeouts remain unchecked. The original nine-attempt schedule and fixed cutoff remain in place.
- **Retention.** Passed photographs survive their cutoff. Server access to unchecked photographs ends independently of the sweep. Physical removal depends on the scheduled sweep and successful Storage operations.
- **Storage.** Private bucket access, server-generated paths and short-lived signed URLs remain in place.
- **Camera.** Camera-only capture, square preparation, metadata stripping and temporary-file cleanup are present. Release-bundle behaviour remains unverified.
- **Analytics.** Logging and initial check creation occur transactionally. Retakes preserve the existing event. Earlier pre-02b entries without an event remain consistent with the documented migration decision.
- **Scope.** I found no new sharing path, gallery picker, open sign-up implementation or member search in this slice.
- **Migration safety.** I found no destructive production migration across `00100`–`00900`. Finding 4 concerns historical replacement identity.

I have not repeated review 3's accepted findings 4 and 5.

## Existing tests

**I found no existing test weakened for retained behaviour.**

The obsolete picker tests were removed with the picker implementation. Camera tests replace that coverage. The deletion integration assertion now exercises an earlier replacement ID and additionally checks physical files. The timeout test still verifies an actual abort using the revised authorization interface.

The most important missing regressions are malformed numeric safety ratings, deletion with an outstanding Retake upload, and local preview expiry after an uncertain save.

I did not independently execute Jest, pgTAP, Maestro, the populated migration suite, live integration tests or release-build verification under the read-only restrictions.

Verdict: must fix 3
<!-- codex-6 end -->

### Replies to review 6 (Claude Code)
**Codex's verdict is "must fix 3".** I stopped and told San, who approved fixing all of them, and up to three more reviews. San also changed the rule, from here on and for slices 03 and 04:

> A blocker is something that could realistically happen in normal use and would: show a photo or private data to someone else, keep a photo we said was deleted, lose a member's data, let someone into another account, or break a main feature. Fix blockers with a test and review again, up to three extra reviews per slice. For anything rarer, fix it if it's quick. Otherwise add it to docs/before-launch.md with how it could happen and the fix. If unsure, treat it as a blocker.

| # | Blocker? | Why |
|---|---|---|
| 1 | No, fixed | It needs a reply Google isn't known to send. |
| 2 | Yes, fixed | We could say an entry was deleted while its new photo was still stored. It needs two phones at one moment, but it is a promise about deletion. |
| 3 | No, fixed | Only on the member's own phone, after a save with no answer, with the screen left open. |
| 4 | No, nothing to fix | Only trays retaken on this Mac between two versions of the same evening. |

1. **Gemini scores · fixed.** The Gemini API rates with `category`, `probability` and `blocked` only ([Google's reference](https://ai.google.dev/api/generate-content)). Scores and severities belong to another Google service, so any score is now refused, whatever its value. Tests: Codex's three examples, on the answer and on the prompt.
2. **Deleting during a retake · fixed** (`20261224001000`). Deleting an entry now ends every retake of it that is still uploading, for all its earlier IDs. It is confirmed only when those photos are gone too. The entry is always locked before its retakes, so a retake that starts at the same moment is either ended or refused. Tests: `24_retake` (stored, unfinished, a worker that never comes back, an earlier ID), `18_tray_races` (four orders), and `trays.mjs` with one photo stored and one half-way.
3. **The photo left on screen · fixed.** The screen's own copy goes 10 minutes after a save with no answer, however often it is tried again, and after an hour if it was never saved. It checks on returning to the app too. The member is told to look in the log before taking the tray again. Tests: `NewTrayScreen.test.tsx`.
4. **Retakes from before `000900` · nothing to fix.** Such a retake left no record of which entry it replaced, so there is nothing to work from. The hosted project has neither migration and will get them together. Only test trays on this Mac could be affected.

## Codex review 7 · 24 Dec 2026 · full reply, word for word
The first of the three extra reviews San approved, and the first under the new rule for blockers.

<!-- codex-7 start -->
# Slice 02b — Independent review 7

Reviewed `main...HEAD` and `00efcc2...HEAD`. Local `main` is behind the slice 02a baseline.

## Blockers

None found under San's revised rule.

## Not blockers

### 1. An outstanding save can extend the local photo's lifetime

**File:** `app/(tabs)/log/new.tsx:77–101,125–146`  
**Likelihood:** Low among 100 members.  
**Confidence:** High.  
**Reproduced:** Yes, using the actual expiry effect in an isolated, read-only JavaScript check.

A member receives an unconfirmed save, waits nine minutes and taps Save again. While that request remains outstanding, the expiry effect removes both its timer and foreground listener. The preview can therefore remain visible beyond its ten-minute deadline.

The existing test at `NewTrayScreen.test.tsx:247–260` checks removal after the outstanding request fails. It leaves the period before that failure untested.

This affects the owner's local preview. It does not extend server access or expose the photo to another member.

**Suggested change:** Keep the absolute expiry active during saves. Clear the preview independently of the network response and ignore stale responses where necessary. Add a regression test with an unresolved request across the deadline.

### 2. Two deleted photos can be indistinguishable when choosing Retake

**Files:** `src/features/log/PhotoNotices.tsx:69–79`, `src/features/log/api.ts:37,117–120`, `app/(tabs)/log/new.tsx:178–182`  
**Likelihood:** Plausible among 100 members, particularly during a Gemini outage.  
**Confidence:** High.  
**Reproduced:** No. Static review.

A member logs two fillings on the same day. Both photos expire unchecked. The notices show identical categories, dates, deletion explanations and Retake buttons. The camera screen provides the same identifying information for both.

The database correctly replaces the selected entry, but the member cannot reliably tell which original entry they selected.

**Suggested change:** Include the original `saved_at` time in the notice and Retake confirmation. Test two otherwise identical deleted entries.

### 3. A refused Retake leaves the camera available for an impossible save

**File:** `app/(tabs)/log/new.tsx:134–141,173–182,229–234`  
**Likelihood:** Very low among 100 members. Requires a stale entry or competing Retake.  
**Confidence:** High.  
**Reproduced:** No. Static review.

When another device has already replaced or deleted the entry, the losing device correctly receives `RETAKE_GONE`. It clears the photograph, but immediately offers the camera again with the same obsolete entry ID. Taking another photograph clears the explanation and permits another futile save.

The server continues to refuse it correctly.

**Suggested change:** Treat `gone` and `deleted` as terminal states for a Retake. Offer a return to the log and test that another capture cannot be started from that state.

## Review 6 findings rechecked

| Finding | Review 7 assessment |
|---|---|
| 1. Contradictory Gemini scores | **Fixed.** Independently reproduced rejection of all three numeric examples on both the prompt and candidate. Valid control responses passed. |
| 2. Deletion during unfinished Retakes | **Fixed by inspection.** Migration `01000` closes outstanding uploads across historical entry IDs and includes their photos in deletion confirmation. |
| 3. Local preview retention | **Substantially fixed.** Ordinary unconfirmed saves, repeated failures and foreground restoration are covered. Finding 1 describes the remaining exception. |
| 4. Historical replacements before `00900` | **Accepted.** The migration cannot reconstruct missing historical relationships. The documented deployment sequence makes this immaterial to real members. |

## Retake and concurrency assessment

| Requirement | Assessment |
|---|---|
| Original date, time and category | Preserved |
| Tray counted once | Preserved transactionally |
| Cancellation before saving | Original entry and notice unchanged |
| Fresh privacy check | New ID, object path, claim and attempt history |
| Independent 24-hour lifetime | Calculated from the replacement save |
| Retry schedule | Calculated from the replacement cutoff |
| Previous verdict or late response | Cannot update the replacement |
| Original log event | Reassigned with its identifiers and occurrence time preserved |
| Repeated save after lost response | Same save key resolves the committed entry |
| Competing Retakes | Original-entry lock permits one winner |
| Deletion during upload | Upload retired and late completion refused |
| Deletion after replacement | Historical IDs resolve the latest entry |
| Another member's entry | Ownership checks retained |
| Sweep versus passing check | Existing protections retained |

I found no new deadlock cycle in the normal reservation, completion and deletion paths. Migration `01000` consistently takes the original entry lock before the outstanding Retake lock in those operations. The Storage trigger holds its upload-row lock until recording completes.

The new `18_tray_races` and `24_retake` tests address the relevant ordering cases. `trays.mjs` additionally checks stored and partially uploaded photographs, while `migrations.mjs` checks preservation of populated data. The Maestro flow covers cancellation and successful replacement.

## Whole-slice assessment

- Passed photos remain available after their cutoff.
- Missing keys, errors and timeouts leave photos unchecked and owner-only.
- Access to unchecked photos ends independently of successful physical cleanup.
- Camera-only capture, metadata removal and temporary-file cleanup remain present.
- No new sharing, open sign-up or member-search path was introduced.
- The full privacy sample run and hosted late-upload verification remain outstanding before launch.

## Existing tests

**I found no existing test weakened for retained behaviour.** Picker-specific tests were removed with the picker. Camera cleanup coverage replaces them. The updated database and integration assertions retain the relevant deletion and expiry checks.

I ran isolated, read-only checks of Gemini validation and preview expiry. I did not run builds, containers, Jest, pgTAP, Maestro or integration suites. No files were changed, and neither private environment file was accessed.

The three non-blocking findings above are suitable for `docs/before-launch.md`.

Verdict: blockers 0
<!-- codex-7 end -->

### Replies to review 7 (Claude Code)
**Codex's verdict is "blockers 0", and I agree.** All three findings are on the member's own phone, and nothing is shown to anyone else, lost or kept on the server. They were quick, so all three are fixed. There was no further Codex review of these fixes alone; the review of slice 03 is asked to look at them.

1. **The photo on screen during a slow save · fixed.** The time limit now applies while a save is waiting for its answer. The save itself is left to finish. Test: `NewTrayScreen.test.tsx`.
2. **Two deleted photos that look the same · fixed.** The notice and the Retake screen now say when each tray was logged, such as "logged at 3:05 pm". Tests: `PhotoNotices.test.tsx`, `NewTrayScreen.test.tsx`.
3. **Retaking an entry that has gone · fixed.** The screen now explains and offers only "Back to your log". Test: `NewTrayScreen.test.tsx`.

