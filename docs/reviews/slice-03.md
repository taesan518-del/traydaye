# Slice 03 review request: open sign-up

Branch `slice/03-open-signup`, built on 24 Dec 2026 from the finished slice 02b branch. Its pull request goes into the 02b branch.

## Questions for San
None of these stopped the work. I picked the safest option for each.

1. **Limits on code emails.** Each address gets at most one code a minute. With invites gone, nothing limits how many different addresses one person can ask for. Auth's own limits and the email provider's are the only stop. I added this to docs/before-launch.md. Do you want a limit per network as well?
2. **Reserved usernames.** Anyone can take a username such as `traydaye`, `admin` or `san`. Should some be kept back?
3. **Someone's address.** Anyone who types an address into the app can tell whether it already has an account, because Supabase Auth's own public endpoint says so. Invites hid this a little. Is that fine for the pilot?

## What changed
- **Joining:** email, emailed 6-digit code, first and last name, username. New and returning members use the same first screen. No invite.
- **Database** (`20261225000100`): first and last name and a unique username on the profile, `join_traydaye`, and a simpler `prepare_signup`. All invite tables, functions and the invite job are removed. No member is deleted. Someone who joined with an invite keeps their first name, and is asked for a last name and username next time.
- **Edge Function `join`** replaces `redeem-invite`.
- **Half-finished sign-ups** carry on at the names screen, on the same phone or after signing in again.
- **Deleting an account** also forgets its last code email, so the same address can join again at once.
- **Privacy notice:** finished. It now says who can find a member, that San sees names, that data is stored in Sydney, what is counted with PostHog, and that everything carries over to the released app. The email screen links to it.
- **Me** shows the member's name and username.
- **Local database only:** the 51 invite accounts on this Mac were cleared by hand, after a backup. No migration does this.
- **Left for the friends slice:** search, friends, the welcome offer, report, block, and removing the unused `friend_code`.

## Check results · 24 Dec 2026
| Check | Result |
|---|---|
| `npm run typecheck`, `npm run lint` | Pass |
| `npm test` | Pass (279 tests) |
| `supabase test db` | Pass (692 tests) |
| `node e2e/api/join.mjs` | All passed, in about 5 seconds |
| `node e2e/api/trays.mjs` | All 102 passed, before the small fixes, which don't touch photos |
| `node e2e/api/migrations.mjs` | All passed, on a database with members and trays |
| 100 people joining, 50 at once | None failed; 0.04 to 0.10 seconds a step |
| `maestro test e2e/` | All 9 flows passed, over two runs. See below |

Maestro failures:
1. **First run, stopped after three flows.** A step I added to hide the keyboard doesn't work on that screen. The Join button is in reach without it, so I removed the step.
2. **Second run: 7 of 9.** `resume_sign_up` and `correct_mistyped_email` waited 10 seconds for a code to be sent while the Mac was overloaded. Both passed when run again on the same build, with no changes.

## Rules touched
1 (service key only in Edge Functions), 2 (RLS, and signed-out users and strangers can't read a name or username), 7 (names are the only free text; the review of patient details in names is through reports, in slice 04), 8 (new migration only), 10 (sign-up built here; no search), 12 and 13 (members keep everything; tested on a database with members and trays).

## New libraries (rule 9)
None.

## Tests replaced
The invite tests went with the invites: 6 database test files, one screen test, `smoke.sh` and the refused-invite flow. What they covered that still exists has new tests:

| Covered before | Now |
|---|---|
| Joining, refusals, one `sign_up` event | `02_join` |
| Two people using one invite at once | `05_username_race` |
| One code email a minute, failed sends | `10_signup_codes`, `join.mjs` |
| Deletion against joining, cleanup and sending | `08`, `09`, `12` and `13`, now without invites |
| The whole path through the real functions | `join.mjs` |

## How to test by tapping
1. Open the app. Tap Privacy notice, then go back.
2. Enter your email, then the code. Locally the code is at http://127.0.0.1:54324.
3. Close the app and open it again: you're still at the names screen.
4. Enter your names and a username. Me shows both.
5. Me > Settings > Sign out. Sign in with the same email: no names are asked for.
6. Join with a second email and the same username: it says the username is taken.
7. Delete the account, then join again with the same email as somebody new.

## Unsure
- `INVITE_RATE_LIMIT_SECRET` is no longer used. Don't set it on the hosted project.
- The app built from slice 02b can't talk to this database. A phone needs the new build.
- The three small fixes after 02b's last Codex review (`fd46ae6`) haven't been reviewed on their own. This slice's review should look at them.

## Codex review 1 · 24 Dec 2026
Codex read `fd46ae6...e8d64d4` in a read-only sandbox. **Verdict: blockers 0.**

### Replies
San's rule: a blocker could realistically happen in normal use, and would show private data, keep a deleted photo, lose data, let someone into another account or break a main feature.

| # | Finding | Blocker? | Why | What I did |
|---|---|---|---|---|
| 1 | The privacy notice misstates what goes to PostHog | No | Nothing private was sent. The wording was wrong, and nobody has read it yet | Fixed: it names Gemini's paid version and the two random codes, and says results of private photos' checks are never sent |
| 2 | Removing the invite tests removed permission tests for the outbox and account deletion | No | The permissions themselves are right | Restored and extended in `03_service_only` |
| 3 | An unfinished account that is cleaned up leaves the names screen going nowhere | No | Needs a clean-up in the seconds between the code and the names, an hour after starting. "Use a different email" already got people out | Fixed: it says so and goes back to the email screen, with a test |
| 4 | Finishing an old invite profile could change its first name | No | No invite account exists any more | Fixed in `20261225000200`: the database keeps the first name and the field is read-only, with tests |
| 5 | Asking for a code shows whether an address has an account | No | It shows neither the member nor anything of theirs, and Auth's own public endpoint says the same | Added to docs/before-launch.md. San decides (question 3) |
| 6 | An address's hash is kept for up to 16 minutes, not one | No | Only a hash, and a little longer than written | Fixed the docs |
| 7 | Weaker tests for the sign-up event and Auth's own refusal | No | A test gap | Restored in `02_join` and `join.mjs`. The friend code isn't tested, because slice 04 removes it |

### Codex's reply, word for word
### Blockers

None identified under San’s rule.

I found no path through the reviewed code that lets an unconfirmed address join, grants access to another member’s account, or deletes an existing member during migration. The username constraint handles concurrent claims and case differences. The migration preserves existing profiles and trays.

### Not blockers

#### 1. The privacy notice misstates what goes to PostHog

**File** `src/features/privacy/notice.ts:21,33`

The notice says each count carries a photo’s check result. In fact, private log results never go to PostHog, and sign-up events have no check result. It also omits the paid Gemini tier and does not explain that a per-log identifier connects related events.

A member could reasonably conclude that their private photo’s check outcome is sent to PostHog.

- **Likelihood** — Everyone who reads the notice encounters the inaccurate wording.
- **Confidence** — High.
- **Reproduced** — Confirmed by comparing the notice with `docs/privacy-rules.md` and `docs/analytics-events.md`. No runtime test.
- **Suggested change** — Name paid-tier Gemini, explain the pseudonymous account and per-log identifiers, and explicitly distinguish shared-photo check outcomes from private ones. Update `src/features/privacy/__tests__/notice.test.tsx:15–23`, which currently accepts the misleading wording.

#### 2. Removing the invite tests also removed live security checks

**Files** `supabase/tests/02_cohort_invites.test.sql:26–29,43–54,72–89` (deleted), `supabase/tests/02_join.test.sql:19–30`

The replacement tests cover direct access to joining, but several unrelated protections lost their regression tests:

- RLS enabled on `analytics_delivery`.
- Signed-out and authenticated clients denied access to the analytics outbox.
- Authenticated clients denied direct outbox inserts.
- Both client roles denied direct `begin_account_deletion` calls.
- Authenticated clients denied direct account cleanup.

A future permissions change could expose analytics or allow unauthorized account freezes without these tests detecting it. The current grants still appear restrictive.

- **Likelihood** — No direct failure expected among 100 users on the current schema. The regression risk applies to subsequent migrations.
- **Confidence** — High.
- **Reproduced** — Confirmed by comparing the deleted assertions with the remaining pgTAP files.
- **Suggested change** — Restore these assertions in a dedicated service-permissions test. They protect behaviour that survived invite removal and are required by rule 2.

#### 3. A stale onboarding session can appear to join repeatedly without progressing

**Files** `app/onboarding.tsx:60–65`, `src/features/auth/AuthProvider.tsx:35–38,98–105`, `src/features/auth/__tests__/OnboardingScreen.test.tsx:65–69`

If cleanup removes an unfinished account between authentication and completion, `join_traydaye` can return `email_unverified`. The screen responds by refreshing the profile. A missing profile with an account state of `none` returns the user to the same onboarding stage, without explaining that they need another code.

The test named “moves to the right screen” only checks that the refresh mock was called.

- **Likelihood** — Very low among 100 people. Requires an unfortunate overlap with cleanup or another account removal.
- **Confidence** — High in the client behaviour, medium in the frequency of the race.
- **Reproduced** — No. Static control-flow review.
- **Suggested change** — Handle `email_unverified` explicitly by clearing the stale session and returning to email entry with an explanation. Test the resulting navigation with the actual provider.

#### 4. Completing an old profile can overwrite its original first name

**Files** `supabase/migrations/20261225000100_open_sign_up.sql:153–160`, `app/onboarding.tsx:75–86`

The migration itself preserves the old name correctly. However, the subsequent completion operation updates `first_name` from the submitted value. An existing member can accidentally replace their original name through autofill or editing while adding their surname and username.

This conflicts with the documented rule that existing members keep their first name and cannot change it.

- **Likelihood** — Very low. The old invite accounts are documented as local-only.
- **Confidence** — High.
- **Reproduced** — No. Confirmed by inspecting the update statement and editable field.
- **Suggested change** — Preserve the stored first name when completing an existing profile and make the prefilled field read-only. Add a test submitting a different first name for an existing member.

#### 5. Asking for a code reveals whether an address is registered

**Files** `supabase/functions/join/index.ts:40–44`, `supabase/migrations/20261225000100_open_sign_up.sql:61–65`

The signed-out endpoint distinguishes confirmed accounts from new addresses through its response. This confirms the concern already raised in the review request. It reveals registration status, although it provides neither profile contents nor account access.

- **Likelihood** — Low in ordinary use by 100 people. Deliberate checking is possible.
- **Confidence** — High.
- **Reproduced** — Confirmed from the response branches. No live requests.
- **Suggested change** — Record San’s decision about registration-status disclosure before launch. If it must be private, send both kinds of code through the server and return an indistinguishable response, including for throttled requests.

#### 6. The documented code-email retention period is shorter than the actual cleanup interval

**Files** `docs/data-model.md:317`, `supabase/migrations/20261225000100_open_sign_up.sql:265`, `supabase/migrations/20261222000300_redemption_and_deletion.sql:173–176`

A send reservation stops preventing another email after one minute, but its hashed address remains until the cleanup job runs every 15 minutes. A reservation created just under a minute before a cleanup run can remain for almost 16 minutes.

- **Likelihood** — Common among 100 new sign-ups.
- **Confidence** — High.
- **Reproduced** — Confirmed by comparing the expiry condition with the cron schedule.
- **Suggested change** — Document the actual retention window or schedule more frequent cleanup. Keep the distinction between throttling and deletion explicit.

#### 7. Some surviving sign-up behaviours have weaker test coverage

**Files** `e2e/api/join.mjs:70–80`, `supabase/tests/02_join.test.sql:53–65`, deleted `e2e/api/smoke.sh` and `supabase/tests/03_redeem_invite.test.sql`

The replacement tests cover the main journey well. However, the old tests also explicitly checked that Auth refused a direct sign-in code request for an unverified address, that the queued sign-up had the expected build, platform and undelivered state, and that the new profile received the expected default outfit and friend code.

The new tests establish that an event exists, without checking all those properties.

- **Likelihood** — Low current user impact. A subsequent configuration or default-value regression could affect every new member.
- **Confidence** — High.
- **Reproduced** — Confirmed by comparing the assertions.
- **Suggested change** — Restore the direct Auth refusal and complete sign-up event assertions. Retain the default-profile checks until the relevant fields are intentionally replaced.

#### Review of the three 02b fixes

- **Slow save** — `app/(tabs)/log/new.tsx:79–106` now keeps the expiry timer and foreground check active during saving. The revised test checks the preview while the request is unresolved.
- **Deleted-photo notices** — `PhotoNotices.tsx:72–74`, `dates.ts:48–53` and `retake.ts:4–6` carry and display the original save time. This addresses the previous ambiguity, although two otherwise identical entries saved within the same minute remain indistinguishable.
- **Missing retake entry** — `app/(tabs)/log/new.tsx:148–168` correctly ends the retake for both `gone` and `deleted`, with a route back to the log. Both outcomes have regression coverage.

I found no blocker in those fixes and no weakening of their existing tests.

**Verification limits** — This was a read-only source and test review of `fd46ae6...HEAD` and `fd46ae6`. I changed no files, accessed neither private environment file, and started no builds, containers or test suites. Runtime behaviour and hosted Auth configuration remain unverified.

Verdict: blockers 0
