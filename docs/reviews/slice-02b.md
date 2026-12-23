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

## What changed
- **Camera** (`TrayCamera.tsx`): the reminder, a square preview, Take photo, Retake, and a screen that explains a refusal and opens Settings. The library picker and its package are gone. Simulator test builds use a made-up picture. `metro.config.js` stops any build for a phone or TestFlight that asks for it.
- **Privacy check:** the Edge Function `privacy-check`, with the prompt and the reading of Gemini's reply in `_shared/gemini.ts`. The model is `gemini-3.5-flash-lite`, confirmed as the stable name in [Google's docs](https://ai.google.dev/gemini-api/docs/models/gemini-3.5-flash-lite). Change it in one line, or set `GEMINI_MODEL`. It uses `generateContent`, because Google's newer Interactions API stores each request for up to 55 days by default.
- **Database** (`20261224000100` to `20261224000300`): `privacy_checks`, the check's steps, retries every minute as they fall due, photos that pass are kept, the `log` event, and the one-time notice.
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
