# Slice 04 review request: friends, report and block

Branch `slice/04-friends`, built on 24 Dec 2026 from the finished slice 03 branch. Its pull request goes into the slice 03 branch.

## San's answers, 25 Dec 2026
Friends stays under Me. Accept and Decline stays when somebody has already asked. Asking again after a no, handling reported names in the dashboard, and the limits are all fine for the pilot. An email when a report arrives waits for the email provider (docs/before-launch.md, To fix 2). San also asked for the two changes under "Added on 25 Dec".

## Questions for San (answered above)
None of these stopped the work. I picked the safest option for each.

1. **Where it is.** Friends and Find members are under Me, and blocked members are in Settings. The welcome offer is on Hall, where new members land. Do you want a Friends tab instead?
2. **Asking somebody who has already asked you.** The app shows their request with Accept and Decline. It doesn't make you friends by itself. Is that right?
3. **Asking again after a no.** The other person isn't told about a no, and can ask again. Blocking stops them. Is that enough?
4. **Names.** Nobody can change a reported name from the app or remove it from search, short of you deleting the account or changing it in the dashboard. Is that enough for the pilot?
5. **Limits.** 60 searches a minute, 30 requests an hour and 20 reports an hour for each member. Are they right?

## What changed
- **Find members** (Me > Friends): by the start of a first name, last name, full name or username. Results show name, username and a plain circle with initials.
- **Requests:** send, accept, decline and cancel. A list of friends, requests received and requests sent. Remove a friend.
- **Welcome offer** on Hall: San, once, with "No thanks". Yes makes the two friends straight away. The account is a server setting.
- **Block:** ends any friendship or request, and neither can find the other. The blocked person isn't told. Unblock in Settings.
- **Report a member** with one of four fixed reasons. San reads them in the Supabase dashboard.
- **Database** (`20261225001000`): four tables, two private ones, and 13 functions. Clients can't read or write the tables at all. The unused friend codes are removed.
- **Privacy notice:** says what is kept about friends, blocks and reports, and that only a count of reports by reason stays after an account is deleted.
- **Not built, as you asked:** sharing, feed, hall. Friends can't see each other's logs.

## Added on 25 Dec
San asked for both (questions 1 and 2 of the report). Migration `20261225001100`.
- **Limits on code emails.** For each address: still one a minute, and now 6 an hour. For each network: 150 different addresses an hour, so that a class of 100 can join on one Wi-Fi. An address counts once an hour, however often it asks. Members' addresses count too, so nobody can check a long list for accounts. Only hashes are kept, for up to about 75 minutes.
- **What people see.** After 6 emails they can still enter the last code, which works for an hour. On a busy network they're told to wait an hour or use another network. The privacy notice says that requests are counted.
- **A wrong message, fixed.** Supabase Auth checks at most 30 codes in 5 minutes for each network. The app called that "That code didn't work". It now says to wait a few minutes.
- **Reserved usernames.** `admin`, `support`, `traydaye`, `san` and similar ones, also with underscores, extra digits or lookalike digits. They are refused like a taken one, now with "That username isn't available". Existing usernames are never touched. San claims `san` with `private.claim_username`.
- **Tests:** `27_code_limits` (39), `28_reserved_usernames` (56), `network.test.ts`, more in the sign-in Jest tests, `join.mjs` and `migrations.mjs`. `25_friends` now clears the count of reports first: a report left by a simulator run made it fail.

**Unsure**
- A member's sign-in emails are sent by Auth's public endpoint, so they are limited by Auth: one a minute for an address and 30 requests in 5 minutes for a network. Our hourly limit of 6 covers addresses that haven't joined.
- Which header holds the real address on the hosted project can only be checked there (docs/before-launch.md, To test 9).

## Check results · 25 Dec 2026, with the limits and reserved usernames
| Check | Result |
|---|---|
| `npm run typecheck`, `npm run lint` | Pass |
| `npm test` | Pass (365 tests) |
| `supabase test db` | Pass (995 tests) |
| `node e2e/api/join.mjs`, `node e2e/api/migrations.mjs` | All passed |
| `node e2e/api/trays.mjs` | All 102 passed, before the fixes for reviews 4 to 6, which don't touch photos |
| `maestro test e2e/` | 9 of 9 flows passed on the final code. `log_a_tray` and `retake_a_tray` are **still to run**: they need the made-up photo checker, which would get in the way of San's testing on the iPhone. |

On the way: two photos San took during my tests stayed on "Checking photo", because the made-up checker was on and not answering. With the real one back, the next check passed the tray and blocked the photo of a screen. One Maestro run failed to start because of a mistake in my command.

## Check results · 24 Dec 2026
| Check | Result |
|---|---|
| `npm run typecheck`, `npm run lint` | Pass |
| `npm test` | Pass (340 tests) |
| `supabase test db` | Pass (880 tests) |
| `node e2e/api/join.mjs` | All passed |
| `node e2e/api/trays.mjs` | All 102 passed |
| `node e2e/api/migrations.mjs` | All passed, on a database with members, trays and a finished slice 03 member |
| `maestro test e2e/` | All 11 flows passed in one run, on the final code |

Failures on the way:
1. **Maestro, first full run: 9 of 11.** `welcome_offer` found the blocker described below. `friends_and_block` looked for Settings while a member's page was still open under Me, which was the script's mistake.
2. **`trays.mjs`, two runs spoiled by me.** I stopped Auth to test an outage while it was running, then killed it, which left local Storage paused. It passed from a clean start.

The real Gemini check wasn't run again, because nothing in it changed since slice 02b.

## Rules touched
2 (RLS on every new table; signed-out people, non-friends and blocked members read nothing they shouldn't), 7 (reports have fixed reasons and no free text), 8 (new migration only), 10 (search built here; nobody becomes friends automatically), 11 (no "add me" link, no extra privacy settings), 12 and 13 (tested on a database with members and trays).

## New libraries (rule 9)
None.

## Tests added
| Test | Covers |
|---|---|
| `25_friends` (158) | Access, search, requests, blocks, reports, the welcome offer, limits and account deletion |
| `26_friends_races` (29) | Two people at the same moment: both asking, accept against block, cancel against accept, both blocking, block against report, and each against deleting an account |
| `migrations.mjs` | Members from before the upgrade become friends, and nothing of theirs is lost |
| Jest `friends/` | Every screen, including lost answers and failures |
| Maestro `friends_and_block`, `welcome_offer` | The whole path by tapping |

The tests that made profiles by hand no longer give them a friend code. Two checks on the friend code's own privacy became checks that it is gone, and that nobody can bring their welcome offer back.

## How to test by tapping
You need two accounts, on one phone or two.
1. On the Mac: `node e2e/api/welcome.mjs`. Join as a new member. Hall offers San. Tap No thanks or Add.
2. Me > Friends > Find members. Type the start of the other account's name. Tap them, then Send friend request.
3. Sign in as the other account. Me > Friends > Accept.
4. Tap the friend. Report them, then block them. Search for them: nobody is found, from either side.
5. Me > Settings > Blocked members > Unblock. You can find each other again, and aren't friends.

## Unsure
- `not_found` for somebody you could see a moment ago could mean they blocked you or are deleting their account. The app says "This member can't be found" for both.
- If two people who have reported each other delete their accounts in the same instant, one deletion may need a second try. The app already asks for one, and the cleanup job finishes it.

## Codex review 1 · 24 Dec 2026
Codex read `9929538...f061ad5` in a read-only sandbox. **Verdict: blockers 0.**

### Replies
San's rule: a blocker could realistically happen in normal use, and would show private data, keep a deleted photo, lose data, let someone into another account or break a main feature. All ten were quick, so all ten are fixed.

| # | Finding | Blocker? | Why | What I did |
|---|---|---|---|---|
| 1 | Blocking someone back shows that they blocked you, and their name | No | Needs a hand-made request to the server. The name is one they had already seen | Somebody who has blocked you is now `not_found` for blocking too, like somebody who isn't there |
| 2 | Find members still lists a person just blocked | No | They could no longer be opened or asked, only seen in the old results | It searches again on coming back |
| 3 | The welcome offer can skip the new request needed after unblocking | No | Only San, and only with an unanswered offer | A block with San, or a friendship with San that ends, closes the offer |
| 4 | Changing San's account while an offer is on screen adds the wrong person | No | The setting is made once | The app sends back who it showed, and the server refuses anybody else |
| 5 | An account being deleted can still unblock | No | Nothing is shown | Refused, with a test |
| 6 | An answered offer can stay on screen if the reload fails | No | A second answer did nothing | Hidden as soon as the answer is taken |
| 7 | "Don't report" can be tapped while the report is being sent | No | The report still arrives | Disabled while sending |
| 8 | "Every member can find you" leaves out blocking | No | Wording | Added to the notice and the names screen |
| 9 | The upgrade test never had a member who had finished joining | No | A test gap | One now finishes first, and names, usernames and "no friendships" are checked straight after |
| 10 | A refused session on the names screen says "Something went wrong" | No | Very rare, and "Use a different email" works | It now says to enter the email again |

While fixing 1, my own same-moment test failed: when two people block each other at once, the second check used what it had read before waiting. Blocks and reports now look again after the wait, with tests for both. I also restored the test of the default outfit.

### Codex's reply, word for word
### Slice 04 — Review 1

Reviewed `9929538...HEAD`, including the migration, app screens, tests, documentation and slice 03 review fixes.

### Blockers

None identified under San’s rule.

The database checks for ordinary friendship creation, private tray access and account deletion look sound. I found no evidence that the migration loses existing members or trays, or that friends gain access to private logs.

### Not blockers

#### 1. Blocking someone reveals whether they blocked you

**Files** `supabase/migrations/20261225001000_friends.sql:565–571,598–600,620–623`

Alex blocks Mina. Mina retains Alex’s member ID from an earlier interaction. Although Alex disappears from search, Mina can successfully block Alex and retrieve Alex’s current name and username through `my_blocks()`. A deleted or nonexistent account produces a different result. Reporting also distinguishes a mutual block from a one-way block.

This contradicts the documented promise that hidden and missing members give equivalent answers.

- **Likelihood:** Low among 100 members. Requires deliberate API use or an overlapping interaction.
- **Confidence:** High.
- **Reproduced:** No. Confirmed through SQL inspection.
- **Suggested change:** Prevent reverse blocking from becoming a way to retrieve a hidden profile. Define how mutual blocks should appear in Settings, and test the combined responses for blocked, deleted and nonexistent targets.

#### 2. Find members still shows someone immediately after blocking them

**Files** `app/(tabs)/me/find.tsx:19–37`, `app/(tabs)/me/person/[id].tsx:71–73`

Mina searches for Alex, opens Alex’s page and blocks them. The app goes back to the existing search screen. Its query has not changed, so the search effect does not run again. Alex remains visible until Mina changes the query or leaves the screen.

The server correctly prevents further access. The screen is displaying information Mina already had.

- **Likelihood:** High whenever someone blocks from search.
- **Confidence:** High.
- **Reproduced:** No. Traced the navigation and state updates.
- **Suggested change:** Clear and refresh search results on focus and foregrounding. Add a test that blocks directly from search and checks the unchanged query afterwards.

#### 3. The welcome offer can bypass the fresh-request rule after unblocking

**Files** `supabase/migrations/20261225001000_friends.sql:507–511,527–547,568–570`, `docs/privacy-rules.md:46`

A member leaves San’s welcome offer unanswered. San blocks that member and subsequently unblocks them. Because blocking never retires the outstanding welcome offer, the member can immediately add San without sending a new request.

The privacy rules explicitly require a new request and acceptance after unblocking. The same problem can arise if an ordinary friendship with San ends before the welcome offer has been answered.

- **Likelihood:** Very low among 100 members. Requires San and an unanswered offer.
- **Confidence:** High.
- **Reproduced:** No. Traced the database transitions.
- **Suggested change:** Retire the relevant outstanding offer when a block is created or an existing friendship with San ends. Test both directions of blocking, followed by unblocking and answering the offer.

#### 4. An outstanding welcome offer can add the wrong account

**Files** `src/features/friends/api.ts:32–34`, `src/features/friends/WelcomeOffer.tsx:17–23`, `supabase/migrations/20261225001000_friends.sql:516–531`

The phone displays San’s account. Before the member taps Add, the dashboard setting changes to another account. The answer contains only a Boolean, so the database creates a friendship with the newly configured account.

The member never agreed to that person.

- **Likelihood:** Very low. Requires changing the server setting while an offer is displayed.
- **Confidence:** High.
- **Reproduced:** No. Confirmed by comparing the request and database function.
- **Suggested change:** Include the displayed account ID in the answer and verify it against the locked server setting. Reject an outdated offer and reload it.

#### 5. An account being deleted can still remove blocks

**File** `supabase/migrations/20261225001000_friends.sql:584–586`

After account deletion begins, an existing session calls `unblock_member`. `hold_pair()` returns false because the account is frozen, but the function ignores that result and executes the deletion anyway.

The account is already hidden and its blocks will eventually cascade away, so I found no resulting exposure of private data. It nevertheless violates the freeze rule.

- **Likelihood:** Very low. Requires a second device or an outstanding request during deletion.
- **Confidence:** High.
- **Reproduced:** No. Confirmed by SQL inspection.
- **Suggested change:** Perform the deletion only when `hold_pair()` succeeds. Add a pgTAP assertion that a frozen caller cannot change an existing block.

#### 6. A completed welcome answer can remain actionable on screen

**Files** `src/features/friends/WelcomeOffer.tsx:10–12,23–31`, `src/features/friends/useLoaded.ts:16–23`, `src/features/friends/useAction.ts:20–29`

A member taps Add San. The database accepts the answer, but the subsequent reload fails. The previous offer remains visible because `useLoaded` retains its data and `WelcomeOffer` ignores `failed`. The buttons become available again.

The database correctly prevents a second friendship, but the member can reasonably believe their answer was lost.

- **Likelihood:** Low, though plausible on an unreliable connection.
- **Confidence:** High.
- **Reproduced:** No. Traced the success and reload-failure paths.
- **Suggested change:** Hide an acknowledged offer immediately. Distinguish an unsuccessful answer from a successful answer followed by a failed refresh.

#### 7. “Don’t report” remains available after submission

**File** `app/(tabs)/me/person/[id].tsx:75–79,117–128`

A member chooses a report reason, then taps Don’t report while the network request is outstanding. The reason buttons are disabled, but the cancellation button remains active. It closes the form without cancelling the submitted report. San can still receive it.

- **Likelihood:** Low, particularly on a slow connection.
- **Confidence:** High.
- **Reproduced:** No. Confirmed through component inspection.
- **Suggested change:** Disable Don’t report while submission is outstanding and make the submitting state clear.

#### 8. The privacy notice omits the blocking exception

**Files** `src/features/privacy/notice.ts:12–17`, `src/features/auth/messages.ts:15`

The notice and onboarding message say every member can find you. Blocking deliberately makes that untrue, and neither statement explains the exception.

The new descriptions of report visibility, private logs and report retention otherwise agree with the implementation I reviewed.

- **Likelihood:** Every member who reads the notice encounters the wording. Actual confusion is less likely.
- **Confidence:** High.
- **Reproduced:** Confirmed by comparing the text with the database rules.
- **Suggested change:** Say that members can find each other unless either person has blocked the other.

#### 9. The migration test never upgrades a completed slice 03 profile

**File** `e2e/api/migrations.mjs:61–73,89–101`

The migration test creates legacy invite profiles, applies all subsequent migrations, and only then completes their names and usernames. A regression that damaged usernames or last names already populated before slice 04 could therefore escape this test.

The assertion describing automatic friendship creation also checks only `welcome_answered_at`, after the test has deliberately created a friendship.

- **Likelihood:** No data loss apparent in this migration. Future regression risk affects every existing member.
- **Confidence:** High.
- **Reproduced:** Confirmed by inspecting the test sequence.
- **Suggested change:** Complete at least one profile before applying `20261225001000`, snapshot its full identity and existing data, and verify both the snapshot and zero friendships immediately afterwards.

#### 10. The slice 03 expired-session fix misses an earlier rejection

**Files** `supabase/functions/_shared/http.ts:33–38`, `supabase/functions/join/index.ts:63–64`, `src/features/auth/api.ts:69–82`, `app/onboarding.tsx:60–72`

If cleanup removes an unfinished account before the Edge Function verifies its token, the function returns HTTP 401. The client throws and shows the generic failure message. The new recovery branch handles `email_unverified` only when the database function actually runs.

The member still has the existing way to return to email entry.

- **Likelihood:** Very low among 100 members.
- **Confidence:** High in the error-handling gap, medium in its frequency.
- **Reproduced:** No. Traced the Edge Function and client paths.
- **Suggested change:** Handle a confirmed invalid onboarding session separately from network failures and test the 401 path through the provider.

### Tests and slice 03 fixes

**I found no weakening of an existing slice 03 assertion protecting behaviour that slice 04 retains.** The removed friend-code assertions correspond to the intentionally removed field. The other fixture changes I inspected remove obsolete friend-code dependencies.

There are some remaining coverage qualifications.

| Area | Review result |
|---|---|
| Friend requests and pair uniqueness | Covered, including simultaneous requests and acceptance against blocking |
| Private logs | Explicit accepted-friend denial assertion in `supabase/tests/25_friends.test.sql:108–109` |
| Block privacy | Missing combined-response and stale-search cases described above |
| Concurrency | Useful two-session tests, but no comprehensive coverage of unblock, decline, removal and welcome interactions |
| Migration preservation | Existing trays and legacy members covered, completed slice 03 profiles missing |
| Slice 03 service permissions | Restored in `supabase/tests/03_service_only.test.sql` |
| Slice 03 first-name preservation | Preserved in the replacement joining function and regression tests |
| Slice 03 sign-up analytics | Build, platform and undelivered-state assertions retained |
| Slice 03 default outfit | The earlier explicit new-profile default assertion still appears absent from `supabase/tests/02_join.test.sql:54–62`. This is a pre-existing coverage gap |
| Slice 03 expired onboarding | Improved, with the remaining 401 case above |

The replacement `join_traydaye` preserves the important verification, account locking, username uniqueness, legacy-name preservation and single-sign-up-event behaviour. I found no unsafe definer search path, newly exposed private table, or new personal-data logging in the reviewed implementation.

**Verification limits:** This was a read-only source review. I changed no files, opened neither private environment file, and started no builds, containers or test suites. Runtime behaviour, race outcomes and hosted configuration remain unverified. The non-blocking findings are candidates for `docs/before-launch.md`.

Verdict: blockers 0

## Codex review 2 · 24 Dec 2026
Codex read `ce92d84`, the fixes above, in a read-only sandbox. **Verdict: blockers 0.** The six fixes below came after it and weren't reviewed again, because none was for a blocker.

### Replies
| # | Finding | Blocker? | Why | What I did |
|---|---|---|---|---|
| 1 | The test for an account being deleted could pass with the old bug | No | The rule itself was right | The test now looks in a separate step |
| 2 | Someone already blocked can only be reported after unblocking them | No | Reporting first works | Report is now next to Unblock in Settings, and leaves the block alone |
| 3 | Find members keeps old results when the app comes back from the background | No | They had already been seen, and can't be opened | It searches again |
| 4 | After a yes or a block, the screen waits for a second request | No | The answer was saved | The screen moves on at once |
| 5 | San's setting could change while an answer waits its turn | No | The setting is made once | The setting is checked again and held |
| 6 | If Auth is briefly down, the names screen says to start again | No | Needs an outage in those seconds, and nothing is lost | `join` and the photo functions now answer "try again" when Auth can't be reached, and "sign in again" only when it refuses the session |

### Codex's reply, word for word
Reviewed `ce92d84` against all ten review 1 findings and replies. I reread the entire 678-line friends migration, the changed tests and the relevant screen and authentication code.

#### Blockers

None identified under San’s rule.

I found no new path to another member’s private data, account access or data loss. I also found no convincing deadlock involving `close_welcome` in the normal app flows. Operations on the same pair are serialized before the profile update, and account deletion takes its conflicting Auth lock first.

#### Not blockers

#### 1. The new frozen-account test can pass with the original bug

**File** `supabase/tests/25_friends.test.sql:209–212`

The test calls `unblock_member` and counts the remaining blocks in the same SQL statement. The count can use the statement’s original snapshot, even if the function deleted the block.

Consequently, the previous broken implementation could still produce the expected `unblocked1`. The production fix itself looks correct.

- **Likelihood** — The coverage gap exists on every run. A frozen member attempting to unblock someone is very unlikely among 100 members.
- **Confidence** — High.
- **Reproduced** — No. Identified through SQL inspection.
- **Suggested change** — Execute the unblock separately, then assert in a subsequent statement that the specific block remains. Verify that this test fails against the previous implementation.

#### 2. A member cannot report someone they have already blocked without unblocking them

**Files** `app/(tabs)/me/blocked.tsx:23–34`, `app/(tabs)/me/person/[id].tsx:71–79`, `supabase/migrations/20261225001000_friends.sql:630–658`

Mina blocks Alex after receiving unwanted requests. She subsequently decides to report the harassment. Alex has disappeared from search and the member screen. Settings shows Alex with only an Unblock button.

The database explicitly permits Mina to report Alex while keeping the block. The app provides no route to do so.

This is a meaningful usability gap, although reporting remains available before blocking and after unblocking.

- **Likelihood** — Low among 100 members, but plausible whenever someone needs to block another member.
- **Confidence** — High.
- **Reproduced** — No. Traced the available navigation and server permissions.
- **Suggested change** — Offer Report alongside Unblock in Settings, reusing the existing fixed reasons and submission behaviour. Test that reporting leaves the block intact.

#### 3. Find members still retains stale results when the app returns from the background

**Files** `app/(tabs)/me/find.tsx:19–35`, `src/features/friends/useLoaded.ts:26–37`

Mina searches for Alex and backgrounds the app. Alex blocks Mina. When Mina returns directly to the search screen, the route can have remained focused throughout. The search effect therefore does not run again.

Review 1 finding 2 is fixed for navigation back from the member screen. The foregrounding case remains.

The stale result contains previously visible information. Opening the member still requires a fresh server check.

- **Likelihood** — Low among 100 members. Requires a block or deletion while an existing search is backgrounded.
- **Confidence** — High.
- **Reproduced** — No. Compared the search effect with the other screens’ foreground handling.
- **Suggested change** — Clear and repeat the current search on the app becoming active. Add a test covering background and foreground without a navigation change.

#### 4. A successful welcome answer still waits for a second network request

**Files** `src/features/friends/WelcomeOffer.tsx:17–20`, `src/features/friends/useAction.ts:20–29`

A member taps Add San. The database accepts the answer immediately, but connectivity deteriorates during the subsequent reload.

`run()` awaits that reload before returning the successful answer to `WelcomeOffer`. Until it settles, the answered offer remains visible with disabled controls.

The new test covers a rejected reload. It does not cover a reload that remains outstanding. The same sequencing delays navigation after a successful block.

- **Likelihood** — Low to moderate among 100 members using mobile connections.
- **Confidence** — High in the sequencing, medium in the duration members would experience.
- **Reproduced** — No. Traced the promises and state changes.
- **Suggested change** — Apply acknowledged success immediately, then refresh separately. Test with a successful answer followed by an unresolved reload.

#### 5. The welcome setting is checked before waiting for the pair lock

**File** `supabase/migrations/20261225001000_friends.sql:545–550`

The server reads the configured welcome account, then waits for the pair lock. If San changes the setting during that wait, the function can still accept the previously configured account.

The new ID argument correctly prevents adding a different person from the one displayed. The remaining issue is that the old account can still be accepted after the setting changes.

- **Likelihood** — Extremely low among 100 members. Requires a configuration change during a competing operation.
- **Confidence** — High.
- **Reproduced** — No. Traced the transaction ordering.
- **Suggested change** — After acquiring the pair lock, verify the setting again under an appropriate row lock. Put the blocked check in its own subsequent statement for clarity. Add a two-session test that changes the setting during the wait.

#### 6. A temporary Auth failure can now be presented as an expired sign-up

**Files** `supabase/functions/_shared/http.ts:33–38`, `supabase/functions/join/index.ts:62–64`, `src/features/auth/api.ts:80–84`, `app/onboarding.tsx:65–68`

Supabase Auth temporarily fails while verifying a valid member’s token. `callerFrom` converts every returned Auth error into `null`. The join function responds with 401, which the new client code interprets as an expired sign-up and attempts to sign the member out.

The original expired-account case is fixed. The new client test distinguishes a phone-side network error from a 401, but it cannot distinguish a server-side Auth outage that has already been converted into a 401.

- **Likelihood** — Very low among 100 members, unless an Auth outage coincides with joining.
- **Confidence** — High in the error-handling path, medium in its frequency.
- **Reproduced** — No. Traced the Edge Function and client together.
- **Suggested change** — Distinguish invalid credentials from temporary Auth service failures in the Edge Function. Return a retryable server error for the latter and test both paths.

#### Review 1 fixes

| # | Finding | Review 2 assessment |
|---|---|---|
| 1 | Reverse blocking reveals a hidden member | Fixed |
| 2 | Stale search after blocking | Fixed for navigation back. Foreground case remains |
| 3 | Welcome bypass after unblocking | Fixed for the configured welcome account |
| 4 | Welcome adds the wrong account | Fixed for the displayed identity. Configuration race remains |
| 5 | Frozen account can unblock | Production fix looks correct. Regression test is ineffective |
| 6 | Answered welcome remains actionable | Fixed after reload settles. Delayed reload remains |
| 7 | Don’t report remains enabled | Fixed |
| 8 | Blocking exception missing from notice | Fixed |
| 9 | Upgrade test lacks completed members | Fixed |
| 10 | Expired onboarding session | Fixed for genuine 401s. Temporary Auth errors remain ambiguous |

#### Locking and test review

- **Block and report:** The separate post-lock SQL statements address the stale-snapshot problem identified during the fixes.
- **Welcome:** `private.is_blocked` is a volatile SQL function, unlike the direct `EXISTS` subqueries previously used by block and report. I found no demonstrated equivalent stale-block failure here. The existing two-session San-blocks-then-Yes test provides useful coverage.
- **Deadlocks:** I found no new conflicting lock order between ordinary friendship removal, blocking, answering the welcome offer and account deletion.
- **Tests:** The changed mutual-block expectations reflect the intended behaviour change. The migration preservation checks are stronger, and the default-outfit assertion has been restored. I found no other weakening of retained behaviour. The new `close_welcome` helper is also missing from the private-helper permission assertion at `supabase/tests/25_friends.test.sql:47–49`, although its public execution privilege is explicitly revoked in the migration.

**Verification limits** — This was a read-only source review. I changed nothing, opened neither private environment file, and started no builds, containers or test suites. Runtime behaviour and concurrency outcomes remain unverified.

Verdict: blockers 0

## Blocker found by the simulator test · 24 Dec 2026
**A new member wasn't offered San when they first reached Hall.** They would have seen the offer only after leaving Hall and coming back. That breaks a main feature in normal use, so it is a blocker under San's rule.

- **Cause:** the app loads the offer when it is told the screen has come to the front. When somebody lands on Hall straight from joining, that never happens. The screen tests faked that signal, and so missed it. `e2e/welcome_offer.yaml` caught it on its first full run.
- **Fix:** opening the screen counts too (`src/features/friends/useLoaded.ts`). A new screen test fails on the old code and passes now.

## Codex review 3 · 24 Dec 2026
Codex read `ce92d84...HEAD`, including the blocker's fix, in a read-only sandbox. **Verdict: blockers 0.** The six fixes below came after it and weren't reviewed again, because none was for a blocker.

### Replies
| # | Finding | Blocker? | Why | What I did |
|---|---|---|---|---|
| 1 | Opening a screen can load twice | No | One extra request. Only a failed second one would matter | The first load is reused, with a test |
| 2 | Screens behind the one in front also reload when the app comes back | No | Extra requests only | Only the screen in front reloads, with a test |
| 3 | A block answered late can close another page | No | The right person is blocked. Needs a slow connection and moving on | It goes back only if the page is still in front, with a test |
| 4 | A slow look for deleted-photo notices can remove a newer notice (from 02b) | No | The notice comes back at the next look | A slow answer never replaces a later one, with a test |
| 5 | Three photo functions answer an Auth outage without their usual error reply | No | The app says it failed either way | They now answer 500 and log only the step and code |
| 6 | The test for an account being deleted no longer checks the answer | No | A test gap | Restored |

### Codex's reply, word for word
#### Blockers

None found. The mount fallback in `useLoaded` addresses the simulator failure that prevented new members from seeing the welcome offer. I found no other demonstrated failure meeting San’s blocker criteria.

#### Not blockers

#### 1. Opening a screen can trigger two loads

**Files** `src/features/friends/useLoaded.ts:27–44`, `src/features/friends/__tests__/screens.test.tsx:20–24`

The installed Expo Router implementation initially has no optional navigation object and obtains it in a subsequent effect. The mount fallback can therefore start a request before the focus effect becomes available. The focus effect then starts another request.

The second request supersedes the first. If the first succeeds and the second fails, Hall can still show no welcome offer.

The new “asks once on opening” test misses this ordering because its mock delivers focus immediately.

- **Likelihood** — High for duplicate requests among 100 members. Low for a consequential failure.
- **Confidence** — High, based on the installed Expo Router source.
- **Reproduced** — No. Static execution trace.
- **Suggested change** — Coalesce the mount load and initial focus load while preserving subsequent refocus loads. Test delayed initial focus as well as missing and immediate focus.

#### 2. Backgrounded screens now reload unnecessarily

**File** `src/features/friends/useLoaded.ts:38–44`

A member opens Friends, visits another member’s page, switches to Log, backgrounds the app and returns. Every mounted screen using `useLoaded` receives the active event, including screens behind the current one.

This creates unnecessary requests and can cause another reload when the member actually returns to those screens.

- **Likelihood** — High among 100 members.
- **Confidence** — High.
- **Reproduced** — No. Traced listener registration and cleanup.
- **Suggested change** — Keep the mount fallback, but limit foreground refreshes to the visible screen. Test foregrounding with multiple mounted screens.

#### 3. A late block response can navigate away from the wrong screen

**Files** `app/(tabs)/me/person/[id].tsx:48–50,59–63`, `src/features/friends/useAction.ts:19–24`

A member confirms a block on a slow connection, navigates back manually and opens another person’s page. The original block succeeds and its completion callback calls `router.back()` against the current navigation state.

The correct person is blocked, but the member can be unexpectedly taken away from the page they are now using.

- **Likelihood** — Low among 100 members. Requires navigation during an outstanding block.
- **Confidence** — High in the unguarded callback, medium in the resulting navigation.
- **Reproduced** — No.
- **Suggested change** — Only navigate back if the originating person screen is still mounted and focused. Test a delayed successful block after leaving that screen.

#### 4. An older Log notice request can overwrite a newer answer

**File** `src/features/log/PhotoNotices.tsx:29–48`

A member opens Log while a privacy check is finishing. The initial notice request is slow. The five-second follow-up finds a deleted photo and displays its notice. The earlier request then returns an empty list and removes that notice.

The deletion remains recorded on the server. A subsequent refresh can restore the notice, but the member temporarily loses the explanation and Retake button.

This is an existing issue found while checking the other focus-dependent screens.

- **Likelihood** — Low among 100 members, especially on unreliable connections.
- **Confidence** — High.
- **Reproduced** — No. Traced overlapping requests.
- **Suggested change** — Give each lookup a sequence number and discard superseded answers, as `useLoaded` already does. Test responses arriving out of order.

#### 5. Three Edge Functions now allow Auth exceptions to escape their error handlers

**Files** `supabase/functions/_shared/http.ts:39–45`, `supabase/functions/save-tray/index.ts:50`, `supabase/functions/delete-tray/index.ts:18`, `supabase/functions/photo-urls/index.ts:18`

When Auth returns a temporary failure, `callerFrom` now throws. These three functions call it before entering their existing `try` blocks.

The member receives a failed operation and can retry. However, the exception bypasses the functions’ controlled error responses and sanitised logging. `join` already handles this correctly.

- **Likelihood** — Very low among 100 members unless Auth experiences an outage.
- **Confidence** — High.
- **Reproduced** — No.
- **Suggested change** — Move caller verification inside each function’s error handler. Add handler-level tests for invalid credentials, rate limiting and temporary Auth failures.

#### 6. The frozen-account regression test loses one assertion

**File** `supabase/tests/25_friends.test.sql:210–213`

The revised test correctly executes the unblock operation before inspecting the specific block row. This fixes the previous ineffective database-state check.

However, it discards the operation’s return value. A future change returning an unexpected result for a frozen account would now pass this particular test.

- **Likelihood** — Very low member impact. This is a regression-coverage gap.
- **Confidence** — High.
- **Reproduced** — No. Compared the old and new assertions.
- **Suggested change** — Assert the `unblocked` response separately, then retain the new specific-row assertion.

#### Other checks

| Area | Assessment |
|---|---|
| Welcome offer | Mount fallback addresses the reported failure. Successful answers hide the offer immediately. |
| Account switching | Protected navigation and user-ID matching prevent ordinary sign-out and sign-in from retaining the previous member’s screens. No cross-account disclosure found. |
| Log focus handling | Calendar, day, tray, photo links, notices and polling still depend on focus. I found no equivalent normal navigation path demonstrating Hall’s missed initial focus. |
| Duplicate actions | The synchronous `running` guard prevents repeated submission within a screen. Blocked-member report forms use the correct member ID. |
| Welcome transaction | The post-lock setting check and row lock address review 2’s configuration race. |
| Auth classification | The installed Auth client represents a missing session as HTTP 400. The helper handles that case and distinguishes ordinary temporary failures. No demonstrated incorrect session retention or sign-out found. |
| Migration test | Removing `profiles.created_at` is justified because the profiles table has no such column. The remaining member-preservation checks are intact. |
| Maestro changes | The variable changes and additional Me-tab tap retain the existing behavioural assertions. |

**Verification limits** — Read-only review of `ce92d84...HEAD`, excluding `docs/reviews/slice-03.md`. I changed nothing, opened neither private environment file, and started no builds, containers or test suites. Runtime behaviour remains unverified.

Verdict: blockers 0

## Codex review 4 · 25 Dec 2026
Covers the limits and reserved usernames, and the small fixes made after each slice's last review: `fd46ae6`, `9929538`, `94c5c39` and `0ed3ae7`. It found nothing to fix in those four.

### Replies (Claude Code)
| # | Decision | Reply |
|---|---|---|
| 1 | Blocker, fixed | A member now counts once an hour for a network, however often they ask (`20261225001200`), so retries can't use up the class's hour. When Auth refuses a network, the app says to wait a few minutes, not one. The test has 100 returning members trying five times each. It fails on the old version. |
| 2 | Not a blocker, San can decide | A burst of 100 codes takes about 12 minutes to get through Auth's limit, with a clear message. Raising it would also give someone guessing codes more tries, so I left it. Written down in docs/before-launch.md. |
| 3 | Not a blocker, before launch | Rare, and it costs one of six emails for an hour. docs/before-launch.md, To fix 3. |
| 4 | Fixed | After a refusal, the email screen offers "I already have a code". |
| 5 | Fixed | `1san`, `the_san` and `real_san` are kept back too. |
| 6 | Before launch | The local gateway isn't Cloudflare, so this can only be tested on the hosted project. docs/before-launch.md, To test 9. |

### Full reply, word for word
### Slice 04 — Review 4

**One blocker and five non-blocking findings.** The blocker concerns returning members signing in together on shared Wi-Fi. The new database limit allows 150 requests, but Auth can refuse emails well before that.

This was a read-only review of the requested changes at HEAD. I did not run builds, containers or tests, change files, or open either private environment file. Reproduction status below distinguishes static analysis from runtime confirmation.

#### Blockers

##### 1. Returning members can exhaust the network allowance before everyone receives a code

**Files** — `supabase/migrations/20261225001100_code_limits_and_reserved_usernames.sql:95–101`, `src/features/auth/api.ts:37–40`, `app/(auth)/index.tsx:31–36`, `src/features/auth/messages.ts:8`

Consider 100 returning members signing in together on one Wi-Fi network.

- All 100 requests count against the database allowance.
- Supabase Auth's OTP endpoint defaults to 30 requests per five minutes per IP, with a burst capacity of 30. Roughly 70 people could receive no email in the initial burst.
- The app tells those people to wait one minute.
- If they follow that instruction, only 50 more requests fit within the database allowance. Auth will have replenished only a fraction of its own capacity.
- The remaining members can be refused for the rest of the database hour, even after Auth has capacity again.

The member path never releases its network count when Auth refuses the email. A single person repeatedly requesting a member's code can also consume the shared allowance.

The new class test at `supabase/tests/27_code_limits.test.sql:71–75` checks database responses only. It cannot establish that everyone receives an email.

[Supabase's published Auth rate limits](https://supabase.com/docs/guides/auth/rate-limits) confirm the separate OTP and verification limits and their replenishment behaviour.

**Likelihood** — High during a synchronised returning-member sign-in, low during ordinary staggered use. Also plausible behind shared carrier NAT.

**Confidence** — High in the code path and failure scenario, conditional on hosted Auth settings.

**Reproduced** — No. Traced statically against the documented defaults.

**Suggested change** — Distinguish Auth's network refusal from the individual email cooldown. Give returning members a way to enter an existing code without requesting another. Reconcile the shared network budget with Auth's actual sending capacity while retaining protection against account enumeration. Add a test covering 100 member requests, Auth refusals and retries.

I consider this a blocker because signing in is a main feature and following the app's own instructions can leave legitimate members unable to use it for most of an hour.

#### Not blockers

##### 2. A class of new members can still encounter significant verification delays

**Files** — `src/features/auth/api.ts:60–65`, `app/(auth)/verify.tsx:37–43`, `docs/before-launch.md:18`, `supabase/tests/27_code_limits.test.sql:71–72`

Even if all 100 new members receive their invitation emails, they still submit their codes to Auth's separately limited verification endpoint.

With the [documented default verification limit](https://supabase.com/docs/guides/auth/rate-limits), a simultaneous burst can leave approximately 70 waiting. At the default replenishment rate, admitting the remaining 70 takes roughly another 12 minutes under ideal conditions.

The new verification message correctly distinguishes this from an invalid code. Members can retry without requesting another email.

**Likelihood** — High for 100 simultaneous new sign-ups sharing one public IPv4 address.

**Confidence** — High under default settings.

**Reproduced** — No.

**Suggested change** — Add verification capacity to the hosted launch checklist alongside email capacity. Test the complete class flow through verification. Consider a timed retry indication to avoid everyone trying again simultaneously.

This is a delay with a working recovery path, so I have classified it separately from finding 1.

##### 3. A late failed invitation can remain counted

**Files** — `supabase/migrations/20261225001100_code_limits_and_reserved_usernames.sql:104–107,126–132,214–215`, `supabase/functions/join/index.ts:49–54`

An invitation starts, takes longer than a minute and eventually fails definitively. Meanwhile, a retry has replaced its `code_sends` row with a new send ID, or cleanup has removed the original row.

When the original failure is released, the database cannot find its ID. Both the original address count and network count remain charged.

The existing release logic correctly protects a later hour from an earlier release, but it loses the information needed to release an older overlapping attempt.

**Likelihood** — Low among 100 people. More plausible during an email-provider incident.

**Confidence** — High in the database behaviour, medium in the frequency of sufficiently late definitive failures.

**Reproduced** — No.

**Suggested change** — Keep outstanding send reservations separately by send ID, with their original address, network and window identity. Preserve the existing one-minute gate independently. Add a test releasing an earlier failed send after a replacement reservation.

##### 4. The app can prevent entry of a valid code already received

**Files** — `app/(auth)/index.tsx:31–36`, `src/features/auth/api.ts:37–40`, `app/(auth)/verify.tsx:48–58`

A returning member requests a code, switches to their email app and finds that the operating system has closed TrayDaye. They reopen it and enter their address again.

Auth refuses another email within the cooldown. The app stays on the email screen, even though the member has a valid code. A network refusal can produce a substantially longer wait.

The new-address path already handles a recent send by proceeding to verification.

**Likelihood** — Low to moderate among 100 people, particularly on phones that frequently discard background apps.

**Confidence** — High.

**Reproduced** — No.

**Suggested change** — Offer an explicit **I already have a code** action, including when sending is rate-limited. Keep verification subject to Auth's existing limits.

##### 5. Several obvious reserved-name variants remain available

**Files** — `supabase/migrations/20261225001100_code_limits_and_reserved_usernames.sql:233–243`, `supabase/tests/28_reserved_usernames.test.sql:16–23`

The normalisation catches many useful variants, including `s_a_n`, `5an`, `san1` and `tr4yd4ye`.

However, the current expressions leave examples such as these available.

| Username | Why it passes |
|---|---|
| `1san` | Only trailing digits are removed |
| `real_san` | `real` is recognised as a prefix for admin/support, but not San |
| `the_san` | The same prefix limitation |
| `trayday3` | `3` is translated to `e`, but the resulting spelling is `trayd aye` only if the original spelling contains the full intended stem |

The last example warrants particular care when extending the tests. In fact, `trayday3` normalises to `traydaye` and **is already refused**. The first three are the actual gaps.

**Likelihood** — Low in ordinary use. More plausible if someone deliberately chooses an official-looking name.

**Confidence** — High for the first three examples.

**Reproduced** — No. Evaluated against the SQL expressions.

**Suggested change** — Add leading-digit handling and a small explicit list of official-looking San variants. Retain positive tests for ordinary names such as `sandra`, `santiago`, `san_lee` and `hassan`.

The welcome offer uses the configured account identity, so claiming a similar username does not itself grant San's privileges.

##### 6. The network test leaves the highest-priority header untested

**Files** — `supabase/functions/_shared/network.ts:9–16`, `e2e/api/join.mjs:165–168`, `docs/before-launch.md:22`

The network helper trusts `cf-connecting-ip` before either of the other headers. The integration test checks forged values for the two lower-priority headers only.

If the hosted gateway passes through a client-supplied value for the preferred header, the network limit will not reliably identify callers. Conversely, if the gateway supplies a common proxy address, unrelated members may share one allowance.

The launch checklist already recognises this uncertainty.

**Likelihood** — Unknown until the hosted gateway is checked. Ordinary IPv6 compression and changing device addresses within a `/64` are handled correctly by the reviewed helper.

**Confidence** — High in the coverage gap. No confirmed hosted defect.

**Reproduced** — No.

**Suggested change** — Keep launch check 9 and record its result before admitting members. Cover the highest-priority header in the integration test wherever the gateway supports a meaningful check. Use only an address source verified to be controlled by the deployed gateway.

#### What I checked

##### A. Changes of 25 December

| Area | Assessment |
|---|---|
| Address limits | Six reservations per fixed hour, case normalisation, one-minute cooldown and address separation look consistent. |
| Network limits | The SQL admits 100 new reservations. Returning-member retries expose finding 1. Shared IPv4 and carrier NAT inherently share an allowance. |
| Failed sends | Ordinary release, duplicate release and protection against decrementing a later window look correct. Late replacement remains a gap. |
| Hour boundaries | The implementation uses an hour beginning with the first request, as the data model specifies. It is not a rolling 60-minute allowance. |
| Deleting and rejoining | Account deletion removes the address reservation and address count, preserving the shared network count. |
| Reserved usernames | Existing usernames remain unchanged. I found no ordinary member route to execute `private.claim_username`. |
| Existing members and trays | No destructive migration of member or tray data found. The migration test includes an existing member with a newly reserved username. |
| Tests 27 and 28 | Useful database and privilege coverage. The class test does not exercise delivery or verification through Auth. |

I compared the five replaced functions with their latest earlier definitions.

| Function | Result |
|---|---|
| `join_traydaye` | Preserves the friends-slice version, including existing first names, duplicate handling and analytics delivery. Adds the reserved-name check. |
| `begin_account_deletion` | Preserves the photo-send guard, deletion state, pending analytics removal and session deletion. Adds address-count removal. |
| `cleanup_accounts` | Preserves the unfinished-account cutoff, deletion conditions and Storage object safeguard. Adds expired-count cleanup. |
| `release_signup_send` | Preserves account locking and adds count release, subject to finding 3. |
| `prepare_signup` | Intentionally replaces the signature and adds the limits. The new signature explicitly revokes client execution and grants service-role execution. |

I found no missing grant or revoke that gives ordinary members access to the reviewed privileged operations.

##### B. Previously unreviewed fixes

| Commit | Checks at HEAD | Result |
|---|---|---|
| `fd46ae6` — slice 02b | Photo expiry during a pending save, unconfirmed saves, terminal retakes, saved-time labels and changed tests | No additional blocker found. The preview clears during a pending save and terminal retakes stop offering another capture. |
| `9929538` — slice 03 | Existing first-name preservation, expired onboarding sessions, privacy copy, service-only permissions and Maestro changes | No additional blocker found. The removed keyboard actions do not remove assertions. The onboarding tests now explicitly check sign-out and first-name preservation. |
| `94c5c39` — slice 03 | Auth outage versus token refusal, including rate limits and server errors | No additional blocker found. Transient Auth failures propagate as retryable failures instead of automatically becoming a rejected session. |
| `0ed3ae7` — slice 04 | Late block responses, focus and reload handling, out-of-order photo notices, guarded photo functions and database tests | No additional blocker found. The wrappers preserve caller verification and existing photo operations. The changed unblock test retains the database-state assertion and adds a response assertion. |

Across B, I found no newly introduced path that exposes another person's photo, retains a photo reported as deleted, or removes a substantive test assertion.

Verdict: blockers 1

## Codex review 5 · 25 Dec 2026
Covers the fixes for review 4.

### Replies (Claude Code)
| # | Decision | Reply |
|---|---|---|
| 1 | Blocker, fixed | One rule for everybody: each address counts once an hour for its network (`20261225001300`). The test has a mixed class of 99 who each ask four times, and a hundredth who still gets a code. My own class test in review 4 first passed on the old version too, because Postgres reused the first answers. It now really asks five times, and fails there. |
| 2 | Fixed | "I already have a code" shows only while the box still holds the refused address. |
| 3 | Accepted | On a network past its limit, somebody could learn that an address was asked about there in the last hour. San has accepted that the app shows whether an address has an account, which tells more. |

### Full reply, word for word
#### Blockers

##### 1. A mixed class can still exhaust its network allowance

**Files** — `supabase/migrations/20261225001200_review_code_limits.sql:35–67`, `app/(auth)/verify.tsx:49–59`, `supabase/tests/27_code_limits.test.sql:91–114`

The review 4 blocker is fixed for 100 returning members. Five attempts each consume exactly 100 network slots.

A mixed class still has a failure scenario.

- 30 returning members and 69 new members request codes on the same Wi-Fi.
- Email delivery is slow. After a minute, 51 new members request another code.
- The network has now consumed all 150 slots.
- The hundredth person arrives and cannot request their first code, even if Auth has capacity.

The exemption applies only to confirmed accounts. Every successful new-address resend consumes another network slot.

**Likelihood** — Low during staggered use, plausible during a coordinated class sign-up with delayed email delivery.

**Confidence** — High in the accounting. Medium in how often enough people would resend together. I am treating this as a blocker under San's uncertainty rule because it can prevent a legitimate member joining for most of an hour.

**Reproduced** — No. Traced statically.

**Suggested change** — Count each address once per network hour for the account-lookup allowance, including unconfirmed addresses. Retain the separate email cooldown and per-address sending limit. Add a mixed-class regression test covering resends and a late arrival.

#### Not blockers

##### 2. A late refusal can offer code entry for the wrong address

**Files** — `app/(auth)/index.tsx:31–47,66–69,80–85`, `src/features/auth/__tests__/EmailScreen.test.tsx:54–61`

Someone submits address A, then corrects the editable field to address B while the request is outstanding. The refusal for A arrives afterwards and restores `refused` to A. The screen displays B, but “I already have a code” opens verification for A.

The new test covers editing **after** the refusal arrives. It misses editing while the request is outstanding.

Verification displays the actual destination and still requires its valid code. I found no account takeover path.

**Likelihood** — Low among 100 people, more plausible on a slow connection.

**Confidence** — High.

**Reproduced** — No. Traced the asynchronous state updates.

**Suggested change** — Disable editing while submitting, or discard responses whose submitted address no longer matches the current input. Add a test using a deferred request.

##### 3. The exemption reveals which returning addresses were recently requested on a shared network

**Files** — `supabase/migrations/20261225001200_review_code_limits.sql:47–60`, `e2e/api/join.mjs:165–170`

Once a network reaches its allowance, a previously counted member receives `client`, while an uncounted member receives `network_limit`.

Someone sharing that network can distinguish addresses previously requested there from other confirmed addresses. This reveals recent request activity, although it does not establish who made the request or whether sign-in succeeded.

**Likelihood** — Very low among 100 ordinary users. Requires deliberate investigation on an exhausted network.

**Confidence** — High.

**Reproduced** — No. The changed integration assertions explicitly establish the distinction.

**Suggested change** — Record this additional disclosure for San's decision. If unacceptable, bind retry eligibility to an opaque receipt held by the requesting device.

##### Other checks

| Check | Assessment |
|---|---|
| 100 returning members | Review 4 blocker fixed. Repeated attempts count once per address and network. |
| Bulk account lookup | No unrestricted lookup of previously unseen confirmed addresses through the exemption. |
| Locking others out | Repeating one confirmed address cannot exhaust the database allowance. Auth's separate shared limits remain. |
| `prepare_signup` | Existing behaviour preserved apart from the intended member exemption and counting. |
| `begin_account_deletion` | Existing safeguards preserved. Removes member markers and address counts while retaining network counts. |
| `is_reserved_username` | Existing checks preserved. Adds the intended leading-digit and prefix protections. |
| Grants | All three signatures are preserved through `CREATE OR REPLACE`. Existing execution permissions remain intact. |
| Tests 27 and 28, Jest and join integration | No substantive assertion weakened. Changed expectations reflect the intended behaviour. Mixed-class retries and outstanding-request edits remain uncovered. |

The previously accepted Auth delay, late failed-send issue and hosted gateway check remain documented appropriately.

Read-only review of `git diff a6c4ccb...HEAD` and the relevant earlier definitions. I changed nothing, ran no builds, containers or tests, and did not open either private environment file.

Verdict: blockers 1

## Codex review 6 · 25 Dec 2026
Covers the fix for review 5.

### Replies (Claude Code)
| # | Decision | Reply |
|---|---|---|
| 1 | Blocker, fixed | The number was mine and too low. docs/before-launch.md now asks for at least 1,000 emails an hour from Auth and the provider, with a check using 100 addresses. If the allowance ever runs out, `join` answers `busy`, the address isn't charged, and the app says to wait a few minutes instead of showing a general error. |
| 2 | Not a blocker, before launch | It takes deliberate abuse. docs/before-launch.md, To fix 4. |
| 3 | Fixed | The address can't be changed while the answer is on its way. |
| 4 | No change needed | There are no hosted members, and the counts last an hour. |

### Full reply, word for word
#### Blockers

##### 1. Slow email delivery can still exhaust the shared Auth allowance

**Files** — `docs/before-launch.md:19`, `supabase/migrations/20261225001300_review_mixed_class.sql:46–68`, `supabase/functions/join/index.ts:49–60`, `supabase/tests/27_code_limits.test.sql:116–133`

The review 5 database blocker is fixed. However, the proposed hosted minimum of 300 emails an hour leaves a separate failure scenario.

- 99 new members join together.
- Email delivery is delayed. Each requests four codes, a minute apart.
- The database permits 396 emails while charging only 99 network slots.
- Auth can exhaust its shared email allowance before the hundredth person requests their first code.

The mixed-class test permits 276 invitation emails alone, before returning members request their sign-in emails. It tests database decisions without exercising Auth's email allowance.

Supabase's [Auth email implementation](https://github.com/supabase/auth/blob/master/internal/api/mail.go) applies its email rate limiter to invitation sends too.

**Likelihood** — Low in staggered use, plausible during a coordinated class signup experiencing delayed delivery.

**Confidence** — High in the database arithmetic. Medium in the exact hosted refusal point, which depends on configuration and replenishment. I am treating this as a blocker under San's uncertainty rule because legitimate members could be unable to join.

**Reproduced** — No. Static analysis and upstream source inspection.

**Suggested change** — Size the hosted Auth and email-provider allowances against the actual retry scenarios, including 600 potential emails for 100 new addresses. Verify the configured capacity before launch. Handle Auth email-limit refusals explicitly instead of returning a generic server error.

#### Not blockers

##### 2. One network can now generate substantially more email

**Files** — `supabase/migrations/20261225001300_review_mixed_class.sql:41–68`, `supabase/functions/join/index.ts:49–53`

A network can request codes for 150 different unconfirmed addresses and repeat each request six times within the hour. That permits up to 900 invitation sends at the database layer, subject to downstream limits.

This could consume shared sending capacity and inconvenience unrelated members. Repeating one address alone cannot exhaust the network count.

**Likelihood** — Very low among 100 ordinary users. Sustained abuse would require deliberate activity.

**Confidence** — High.

**Reproduced** — No. Traced the counters statically.

**Suggested change** — Monitor aggregate invitation volume and introduce a separate abuse control for excessive sending that accommodates legitimate class retries.

##### 3. A late successful response still opens verification for an edited address

**Files** — `app/(auth)/index.tsx:31–49,62–78`, `src/features/auth/__tests__/EmailScreen.test.tsx:61–69`

Someone submits address A, corrects it to B while waiting, then receives a successful response for A. The app opens verification for A.

The review 5 refusal-button issue is fixed. However, successful responses still navigate using the original address, and late errors can still appear against the corrected input.

Verification displays the destination and requires its valid code. I found no account takeover path.

**Likelihood** — Low among 100 people, particularly on slow connections.

**Confidence** — High.

**Reproduced** — No. Traced the asynchronous state changes.

**Suggested change** — Disable editing while submitting or discard responses for superseded addresses. Add a deferred-success test alongside the new refusal test.

##### 4. The migration forgets existing network exemptions

**Files** — `supabase/migrations/20261225001300_review_mixed_class.sql:6–9,48–57`

The migration deletes existing `member` markers while retaining network totals. A network with 100 returning members counted immediately before deployment could exhaust its remaining 50 slots when those members retry afterwards.

**Likelihood** — Effectively zero for this pilot under the rule prohibiting real hosted members before open signup. The discrepancy also expires naturally.

**Confidence** — High.

**Reproduced** — No. Static migration inspection.

**Suggested change** — Preserve existing markers by renaming their kind through a transitional constraint, or document that deployment occurs before real signup traffic.

##### Other checks

| Check | Assessment |
|---|---|
| 100 returning members | Five attempts each consume 100 network slots. |
| 100 new members | Repeated requests consume 100 network slots. The six-email address limit remains. |
| Mixed class | Review 5's network-counting blocker is fixed. |
| Failed emails | A known failure releases the address reservation and count. Retrying retains the existing network marker. The previously documented late-failure issue remains. |
| Bulk account lookup | No unrestricted lookup of previously unseen confirmed addresses through the new exemption. San's accepted disclosure remains. |
| `prepare_signup` | Other behaviour preserved, including locking, cooldown and address limits. |
| `release_signup_send` | Address refund and attempt identification preserved. Network refunds intentionally removed. |
| `begin_account_deletion` | Existing safeguards preserved. Removes the renamed markers. |
| Grants | All three signatures preserved through `CREATE OR REPLACE`. Existing execution permissions remain intact. |
| Dropped `code_sends.network` | No remaining live dependency found. Historical migrations contain superseded references. |
| Tests | No substantive assertion weakened. Changed refund and cleanup expectations reflect the new design. The returning and mixed-class loops execute individual rounds. `e2e/api/join.mjs` is unchanged. |

Read-only review of `git diff 5b4be21...HEAD` and relevant earlier definitions. I changed nothing, started no builds, containers or test suites, and opened neither private environment file.

Verdict: blockers 1

## Codex review 7 · 25 Dec 2026
The last one for this slice. Covers the fix for review 6, and the whole sign-up change once more for blockers.

### Replies (Claude Code)
| # | Decision | Reply |
|---|---|---|
| 1 | Not a blocker, before launch | Very unlikely with the required allowance. docs/before-launch.md, To fix 5. The app code stays as reviewed. |
| 2 | Fixed | The launch check now covers both numbers and six rounds of 100. |

### Full reply, word for word
#### Blockers

None found.

**Review 6’s blocker is resolved.** `docs/before-launch.md:20` now requires both Supabase Auth and the email provider to support at least 1,000 emails an hour. That covers 100 new members requesting six codes each, with 400 emails to spare.

Nothing is hosted yet, and completing the checklist is mandatory before real members join. I therefore consider the configuration requirement sufficient for this review. Actual hosted capacity remains unverified.

#### Not blockers

##### 1. Returning members can receive the wrong waiting advice

**Files** `src/features/auth/api.ts:39–42`, `src/features/auth/messages.ts:8`, `src/features/auth/__tests__/api.test.ts:52–57`

Supabase uses `over_email_send_rate_limit` for both an individual email cooldown and exhaustion of the shared email allowance. I confirmed this in [Supabase Auth’s email implementation](https://github.com/supabase/auth/blob/master/internal/api/mail.go).

If the shared allowance runs out, a returning member requesting a code is told to wait one minute. They may retry and receive the same answer. New members correctly receive the more general `busy` message.

This affects both the initial request and resend. Returning members have no database address reservation to release.

**Likelihood** — Very low among 100 people with the required hosted allowance.

**Confidence** — High.

**Reproduced** — No. Verified by tracing both implementations.

**Suggested change** — Use wording that accommodates either cause for returning members, or distinguish the causes where Auth provides reliable information. Update the corresponding test.

##### 2. The hosted capacity check could pass with the old allowance

**File** `docs/before-launch.md:20`

Asking for one code each for 100 different addresses would also succeed with the previously inadequate 300-email allowance. If the hosted configuration were entered incorrectly, that exercise alone would not reveal it.

The explicit requirement to configure 1,000 emails an hour remains sufficient, so this is a verification gap.

**Likelihood** — Low among 100 people. It requires a configuration mistake before launch.

**Confidence** — High.

**Reproduced** — No. Arithmetic and checklist inspection.

**Suggested change** — Require confirmation of both configured allowances and a load exercise covering six rounds of 100 requests, respecting the cooldown.

##### Other checks

| Check | Assessment |
|---|---|
| New-address `busy` | Correct. `sendOutcome` recognizes the refusal, `mustRelease` requires release, and `join` attempts release before returning `busy`. |
| Address reservation | The matching reservation is deleted and its address count refunded. The network marker intentionally remains. The previously documented late-failure exception remains. |
| Initial request | `busy` displays the waiting message and allows entry of an existing code. |
| Resend | `busy` displays the waiting message without preventing verification. |
| Read-only email field | Correct. Validation happens before locking. Success, refusal and thrown errors all reach `finally`, which restores editing. No new permanent lockout found. |
| Full sign-up change | No additional blockers found in the migrations, account cleanup, permissions, network counting, reserved usernames or authentication flow. |
| Weakened tests | No substantive weakening found. The deferred-refusal test was replaced with a deferred-success test checking that editing is disabled and restored. The separate refusal-address test remains. |

I reviewed both requested diff ranges and the review 6 replies. This was a static review. I changed nothing, ran no builds, containers or test suites, and opened neither private environment file.

Verdict: blockers 0
