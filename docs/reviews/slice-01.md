# Slice 01 review request: project foundations and invite-only sign-in

Branch `taesan518-del/slice/01-foundations`. Ready for Codex's third review. Replies are under each finding in "Codex re-review".

## What changed since the re-review (22 Dec 2026)
- **One locking rule for findings 1, 2 and 4** (`b33a778`, migration `20261222000700_account_locking.sql`). Preview, join, delete, cleanup and sending a code all take one database-wide lock, then the account's `auth.users` row, and only then read the state they decide on. data-model.md, "Account and invite locking", has the rule and a table of every overlap.
- **Crash reports carry no message** (`d0cf107`). San reversed the earlier decision to keep it.
- **To test the typo fix by tapping:** enter an invite, send a code to a wrong address, tap Back, correct the address and send again. It works straight away and you can finish joining. Maestro does this in `correct_mistyped_email`.
- No new library. Rules touched: 1, 2, 7 and 8.
- **Please check:**
  - A fifth private table, `code_sends`, holds a SHA-256 hash of the email, a random send ID and a time. An email hash can be confirmed by someone who guesses the address, so it is still personal data. The table has RLS on and no grants.
  - Cleanup now counts its hour from the person's last sign-up step, not from when the account was created.
  - Someone who switches back to an address that was sent a code under a minute ago is asked to wait.
  - Sentry's native reporter is off, so crashes outside JavaScript won't be reported.
  - The single lock suits 20 to 40 people. It should be split per account before a much larger release.

## What changed

**App (Expo SDK 58, React Native 0.88, TypeScript strict, Expo Router).**
- `app/`: the root layout sends each user to one of three route groups:
  - signed out: `(auth)`
  - signed in without a profile: `onboarding`
  - member: `(tabs)`
- `app/(auth)`: invite code → email → 6-digit code from Supabase Auth. "Already a member? Sign in" skips the invite for returning members.
- `app/onboarding.tsx`: the profile form shows the display name from the invite, read-only, with a Join button. A signed-in user with no profile (after a restart or deletion) is asked for an invite here. No profile can be created without one.
- `app/(tabs)`: placeholder Hall, Log and Me tabs with default styling. Me > Settings has Sign out and Delete account.
- `src/features/auth/`: validation, sign-in API calls, the auth provider and copy.
- `src/lib/`:
  - the Supabase client, which keeps the session in the Keychain/Keystore
  - Sentry with scrubbing
  - plain UI components
- Sentry is off unless `EXPO_PUBLIC_SENTRY_DSN` is set. No PostHog SDK is in the app (analytics-events.md: the app never calls PostHog).

**Database** (seven new migrations; the last two came from the reviews, `supabase/migrations/20261222000*`):
- `cohort_invites`:
  - Code format: 10 symbols from `23456789ABCDEFGHJKMNPQRSTUVWXYZ`, shown as `ABCDE-23456`.
  - Single-use, with `used_by` unique and cascading with the account.
  - RLS on, no client grants. San issues codes with `select private.issue_invite('Alex', now() + interval '30 days')`.
- `profiles`: the data-model.md columns.
  - RLS: only the owner can read or update, and only while not being deleted.
  - Column grants: clients can change `outfit` only.
  - Until outfit items exist, `outfit` must be `{}`, so unknown items are rejected.
- `analytics_delivery`: the outbox, limited to `sign_up` for now (check constraint, one per actor). RLS on, no client grants. **No emitter yet**, as San decided, so nothing is sent to PostHog.
- Service-role-only functions:
  - `preview_invite`
  - `redeem_invite`: locks the invite, then creates the profile and the `sign_up` row in one transaction
  - `begin_account_deletion`: freezes the account and cancels pending events
- **Invite rate limit** (`20261222000400`, limit raised by `20261222000500`):
  - `check_invite` allows 30 failed guesses per client per 15 minutes. A failed guess is a code that was never issued. Used and expired codes are refused the same way but don't count.
  - While a client is limited, every code is refused, valid or not, and no name is returned.
  - The client key is an HMAC of the caller's IP address. The key is `INVITE_RATE_LIMIT_SECRET` if set, otherwise the service key.
  - Failures live in `private.invite_failures` (RLS on, no grants), and pg_cron purges them after 15 minutes.
- `private.cleanup_accounts`, run by pg_cron every 15 minutes, removes:
  - Auth users with no profile an hour after their last sign-up step (abandoned sign-ups)
  - deletions that stalled more than an hour after the freeze

**Edge Functions:**
- `redeem-invite`, with actions `check`, `start`, `preview` and `complete`. All four go through the rate limit; a limited client gets HTTP 429 `{status: rate_limited}`, and the app says to wait 15 minutes. The user ID always comes from the verified JWT, never the body. Missing, used and expired codes all give `invalid_invite`.
- `delete-account`: freezes the account, then deletes the Auth user. The delete cascades to the profile, the used invite and the outbox. The function can safely be retried.

**Config** (`supabase/config.jsonc`):
- `enable_signup: false`
- a code-only email template (`supabase/templates/otp.html`)
- `verify_jwt` off for `redeem-invite` (see Unsure 2) and on for `delete-account`

`supabase/seed.sql` adds 200 local-only test invites for Maestro.

## Decisions San made for this slice (22 Dec 2026)
1. No username or graduation year for now. The profile form shows only the invite's display name and a Join button, so data-model.md is unchanged. The task's "username validation" Jest test doesn't apply. Jest covers invite code, email and one-time code validation instead.
2. Invites are single-use, as data-model.md says. "Cannot be used more than its maximum" means a maximum of 1.
3. `sign_up` is queued in the server outbox only, with no sender until a later slice.
4. Node 22, Java and Maestro installed locally. San installed Xcode. I also installed CocoaPods through Homebrew, because the iOS build needs it.
5. (Second round) Rate-limit invite checks: 5 failed attempts per device or IP per 15 minutes. It's keyed on IP only, because a device ID would come from the client and could be forged.
   (Third round) Raised to **30 per IP per 15 minutes**, because many members may join on one Wi-Fi network and share an IP. San asked for the codes to be checked first; see "Is 30 safe?" below. The change is a new migration, `20261222000500`, which replaces `check_invite`. `20261222000400` is not edited (rule 8).
6. (Second round) Don't set up the hosted project until slice 01 passes review.
7. (Second round) Queue `sign_up` from before the pilot and send it when the window opens, not drop it. This is written into analytics-events.md:
   - It keeps its real `timestamp`, and its `pilot_day` is 1. San confirmed both in the third round.
   - It isn't sent before 18 January 2027.
   - The cleanup job never removes it (pgTAP).
   - Nothing sends it yet, because there is no emitter in this slice.

## How to test by tapping

Setup (once): `npm install`, `supabase start`, fill `.env.local` from `supabase status` (see README), then `npm run ios`.

1. Issue an invite in Studio (http://127.0.0.1:54323 > SQL editor): `select private.issue_invite('Alex', now() + interval '1 day');`
2. In the app, enter the code (case, spaces and dashes don't matter) and tap Continue. Enter an email and tap Send code.
3. Open Mailpit (http://127.0.0.1:54324), copy the 6-digit code, enter it and tap Verify.
4. The profile screen shows "Alex", read-only. Tap Join TrayDaye. You land on Hall, with Hall, Log and Me tabs.
5. Me > Settings > Delete account > Delete. You're back on the invite screen.
6. Tap "Already a member? Sign in" and enter the same email. You're told there's no account and need an invite. Entering the old code says it isn't valid.

Also try:
- a made-up code such as `ZZZZZ-99999` (refused on the first screen)
- a wrong 6-digit code (refused)
- killing the app after verifying but before Join (on reopening, it asks for the invite again)

**On a real phone:** the local stack listens on the Mac. Set `EXPO_PUBLIC_SUPABASE_URL` to the Mac's LAN address (for example `http://192.168.1.20:54321`), and read the code from Mailpit on the Mac. Real emails need a hosted project with SMTP (see Unsure 8).

## Tests added

- **pgTAP** (`supabase test db`, 118 assertions, all passing):
  - `01_profiles_rls`, 24 assertions:
    - signed-out clients can't select, insert, update or delete profiles
    - only the owner reads and edits their own profile
    - the owner can't change the display name, friend code, `deleting_at` or ID
    - unknown outfit items are rejected
    - a non-friend, a signed-in user without a profile and a frozen account read and edit nothing
  - `02_cohort_invites`, 28 assertions:
    - no client access to invites or the outbox
    - no client can call the redemption, deletion, cleanup or issuing functions
    - code and name constraints
  - `03_redeem_invite`, 27 assertions:
    - unknown, expired, unverified and bad-client cases are refused and create nothing
    - first use creates the profile and one `sign_up`
    - **second use by another user is refused**
    - an existing member can't consume a second invite
    - a used invite is deleted with its account
  - `04_account_deletion`, 14 assertions: freeze, outbox cancellation, cascades, old code refused after deletion, cleanup job and schedule, and a live member's queued `sign_up` surviving cleanup.
  - `05_invite_concurrency`, 6 assertions: **two real concurrent sessions** (via dblink) redeem the same code. The second waits on the lock and is refused, and exactly one profile is created.
  - `06_invite_rate_limit`, 16 assertions:
    - no client access
    - failures 1 to 30 are each answered `invalid_invite`, not limited. The first 29 are checked in one assertion over a loop, which is why the count fell from 19; each of the 29 answers is still checked
    - the next check after 30 failures is refused, even for a valid code, with no name returned
    - with migration `20261222000500` removed (limit 5), this file fails 3 of 16, so it really tests the new limit
    - refusals while limited aren't recorded
    - other clients aren't affected
    - expired codes don't count
    - the limit lifts after 15 minutes
    - the purge job and its schedule
- **Jest** (`npm test`, 30 tests, all passing):
  - validation: invite code, email, one-time code
  - `authStage` routing
  - Sentry scrubbing
  - an RNTL test of the invite screen: malformed, server-refused and rate-limited codes are refused, a valid code moves on, and the offline message shows
  - `api`: HTTP 429 becomes `rate_limited` on React Native, where the error isn't a `Response`. This test fails against the old check
  - `AuthProvider`: the pending invite and email are forgotten when the session ends, including deletion, which signs out through Supabase directly. This test fails without the fix
- **Maestro** (`e2e/`):
  - `new_member_reaches_hall`
  - `invalid_invite_refused`
  - `delete_account`: acceptance 2, including "signing in again asks for an invite"
  - Helper scripts read a free seeded invite and the code from Mailpit. The invite picker starts at a random seeded code, because codes of deleted test accounts no longer exist and checking them counts towards the rate limit.
  - All three pass, on two consecutive runs.
  - **How to run:**
    1. Build a Release app for the simulator, which embeds the JavaScript bundle so no Metro is needed. The Debug build's Metro port 8081 was taken by San's other TrayDaye checkout. Command, from `ios/` after `npx expo prebuild` or a first `npx expo run:ios`:
       `xcodebuild -workspace TrayDaye.xcworkspace -scheme TrayDaye -configuration Release -sdk iphonesimulator -derivedDataPath build ONLY_ACTIVE_ARCH=YES ARCHS=arm64 build`
    2. Install the app on a booted simulator with `xcrun simctl install`.
    3. Run `maestro test e2e/`.

    The first build takes about an hour, mostly dependencies; later builds take minutes.
- **API smoke** (`bash e2e/api/smoke.sh`, 33 checks, all passing): the whole sign-up and deletion path against the local Edge Functions and Auth. It also checks the rate limit (the 30th failed guess is still answered, the next gets 429, a forged `X-Forwarded-For` doesn't get round it, only hashed keys are stored). Locally every caller shares one gateway address, so the script clears the failure table before and after it runs.

## Found and fixed by running Maestro
1. **Members landed on Me instead of Hall** after joining. Expo Router opened the tab whose folder has an `index` route. Fixed with `unstable_settings = { initialRouteName: 'hall' }` in the tabs layout.
2. **The invite and email stayed in memory after deletion.** `deleteAccount` signs out through Supabase directly, so the provider never cleared them, and the returning sign-in screen pre-filled the old email. The provider now clears them on any sign-out, and after joining. Jest covers this.
3. **The rate-limit message never showed on a device.** A 429 showed "Something went wrong" because `instanceof Response` fails on React Native. The status is now read without it. Jest covers this.
4. Content under translucent iOS headers was hidden (the name on Me). Screens under a header now let the scroll view handle the inset. Checked on screen (third round, rebuilt Release app, iPhone 18 Pro simulator): the name on Me shows below the "Me" header, and Settings, Sign in and Check your email all start below their headers with nothing hidden.
5. Test isolation: some pgTAP counts included accounts left by Maestro runs. Each pgTAP file now starts from empty tables inside its own rolled-back transaction. No assertion changed.

## Rules touched
- **1.** The app holds only the anon key. The service role is used only inside Edge Functions. The exported iOS bundle was checked for it.
- **2.** RLS is on for `profiles`, `cohort_invites` and `analytics_delivery`. pgTAP covers signed-out users, non-friends and frozen accounts. Friendships and blocks don't exist yet, so the blocked-user case starts with the friends slice.
- **7.** The only personal fields are the first name San sets and the email, which stays in Auth.
- **8.** Changes are in new migration files only.
- **9.** New libraries, listed below.
- **10.** Public sign-up is off: `enable_signup: false`, and only `redeem-invite` creates users.

## New libraries (rule 9)
| Library | Reason |
|---|---|
| expo-router, react-native-screens, react-native-safe-area-context, expo-linking | Expo Router (required by AGENTS.md) and its peers |
| expo-constants | App version for the `app_version` check at redemption |
| expo-status-bar | Came with the Expo template |
| @supabase/supabase-js | Supabase Auth, database and Edge Function calls (the Edge Functions use the same package through `npm:`) |
| expo-secure-store | Keeps the Auth session in the iOS Keychain or Android Keystore instead of plain storage |
| @sentry/react-native | Sentry, required by the task |
| react-dom (19.3.0) | Pinned to match `react` and resolve an npm peer conflict from expo-router's web dependencies. Not used directly |
| jest, jest-expo, @types/jest, @testing-library/react-native | Jest and RNTL, required by AGENTS.md |
| eslint, eslint-config-expo | `npm run lint` |

## Unsure, or departures for Codex to check
1. *(Superseded by the reply to Codex finding 4: new users now stay unconfirmed until they enter the emailed code.)* **Auth users are created already confirmed** in `start`. With public sign-up off, Auth refuses to email a code to an unconfirmed user (`signup_disabled`). Nobody has a password, so the only way to get a session is the emailed code. Holding a session still proves the email, and no profile exists until `complete`. Someone with a valid code can create Auth users for other people's emails. They can't sign in as them, and cleanup removes those users after an hour.
2. **`redeem-invite` has `verify_jwt: false`.** Its signed-out actions are public by design (the anon key is public anyway), and it checks the JWT itself for `preview` and `complete`. This lets the Maestro scripts run without a key in the repo.
3. **The rate limit trusts the gateway's address headers.**
   - Locally, Kong sets `x-real-ip` and appends to `x-forwarded-for`. The function uses `x-real-ip`, or failing that the last `x-forwarded-for` entry, so a client can't forge its key.
   - The headers on the hosted project must be checked before the pilot. If a proxy's own address shows up there, every member would share one limit.
   - Even on the right IP, members on one shared network (a dental school's Wi-Fi) share a limit. That is why it is now 30: it would take 30 mistyped codes in 15 minutes to hold the group up. Mistyping a real but used or expired code doesn't count.
   - **Is 30 safe?** Checked before the change:
     - A code is 10 symbols from 31, so 31^10 ≈ 8.2 × 10^14 codes (about 49.5 bits). `private.random_code` draws from `gen_random_bytes` (a cryptographic source), rejecting bytes ≥ 248 so every symbol is equally likely.
     - At 30 guesses per 15 minutes, one address gets 2,880 a day. With 100 live invites (more than the pilot needs), the chance that one address finds any invite in 60 days is about 2 × 10^-8. Even 10,000 addresses together, about 2 × 10^-4.
     - The limit is per full IP address. An attacker with an IPv6 block can rotate addresses, which makes the limit weak for them; the code's length is what protects it, and at 1,000 guesses a second for 60 days the chance is still about 6 × 10^-4. Limiting IPv6 by /64 would close this. I didn't add it, because it changes the client key and wasn't asked for.
     - Expiry dates keep the number of live invites low: issue them close to when they're handed out.
   - **Supabase Auth has its own per-IP limits.** The local config uses the defaults: 30 sign-in requests and 30 code checks per 5 minutes per IP. On the hosted project, the built-in email service also sends only 2 emails an hour in total. If a whole group joins at once on one Wi-Fi network, these could stop people before the invite limit does. These are hosted-project settings (Unsure 8): custom SMTP, and raised Auth limits, before onboarding day.
   - Only codes that were never issued count. That one detail differs from the response, and it lets Maestro skip used test invites without being limited.
4. **Not done at redemption yet:** starter outfit items and the founding sunglasses. The tables come with the avatar slice, which must also give them to members who already exist. Each profile does get its friend code now.
5. **Account deletion doesn't yet** purge Storage, tally reports or delete the PostHog person. Nothing exists to purge or tally, and nothing is sent to PostHog. The comment in `delete-account` says these must land before those slices ship.
6. **`sign_up` before the pilot:** San decided, and it's now in analytics-events.md. San has confirmed the real timestamp and `pilot_day` = 1.
7. **Returning sign-in reveals whether an email has an account.** Auth answers `otp_disabled` for unknown emails, and the app shows "no account, you need an invite". This matches acceptance 2, but it is account enumeration. It doesn't happen on the invite path.
8. **Hosted project (deferred until this slice passes review, as San decided).** `config.jsonc` only configures the local stack. Before the phone pilot, the hosted Sydney project needs:
   - public sign-up off
   - the email template
   - SMTP
   - function JWT settings
   - pg_cron
   - deployed functions
   - `INVITE_RATE_LIMIT_SECRET`
   - a check of the forwarding headers (Unsure 3)
   - Auth rate limits raised for group onboarding (Unsure 3)
   - Auth's email `max_frequency` at 60 seconds or more. Sign-in codes for already verified addresses are throttled only by Auth, and the local value is 1 second
   - the invite email template
   - `verify_jwt` on for `delete-account`
   - [ ] **Must be tested before launch (San, 22 Dec 2026): the hosted gateway checks login tokens for `delete-account`** (Unsure 14). Don't launch until all three pass on the hosted project:
     - A forged token (wrong signature, random user ID, not expired) gets **401**. A 200 with `deleted` means the gateway check is off.
     - A genuine but expired token gets **401**.
     - A valid token for a test account deletes that account, and a retry with the same token answers `deleted`.

     `e2e/api/smoke.sh` runs the first and third against the local stack, and refuses to run against a hosted one, so these need a separate hosted run.

   `.env.local` currently points at the local stack.
9. Cleanup deletes `auth.users` rows directly in SQL rather than through the Auth admin API. The cascades do the rest.
10. **Display names** must be 1 to 30 letters, Unicode allowed, as data-model.md says. That rejects names like "Mary-Jane" or "D'Arcy".
11. **Bundle ID `com.traydaye.app`** is confirmed (San, 23 Dec 2026). It must be registered with Apple before the first TestFlight upload.
12. **Edge Functions aren't typechecked.** Deno isn't installed, and `tsconfig.json` excludes them. ESLint covers them, and the smoke script exercises them.
13. The concurrency test commits through dblink with the local default password. It uses random IDs and cleans up after itself.
14. **(After Codex's review) Retrying a deletion relies on the gateway's `verify_jwt` for `delete-account`.** A forged token could at worst finish a deletion its user already started, or be told a nonexistent user is deleted. It can't start one. The hosted project must keep `verify_jwt` on for this function. Testing that is a launch requirement (Unsure 8).
15. **(After Codex's review) Private service tables aren't in data-model.md:** `invite_failures`, `issued_invite_codes`, `account_deletions` and `pending_signups`. None is readable by clients, and none stores names, emails or raw IPs. **Resolved:** San said yes, and data-model.md now lists them under "Private service tables" and in the access matrix. The re-review fixes added a fifth, `code_sends`, which is documented there too.

## Verification (22 Dec 2026, after the re-review, at `7479668`)
| Command | Result |
|---|---|
| `npm run typecheck` | pass |
| `npm run lint` | pass |
| `npm test` | pass, 57 tests. Jest warns that a worker was slow to exit; no test fails |
| `supabase test db` | pass, 492 assertions in 13 files, including Codex's `07` unchanged |
| `maestro test e2e/` | pass, 4 of 4 flows (iPhone 18 Pro simulator, iOS 27.3, Release build with the code of `b33a778`) |
| `bash e2e/api/smoke.sh` | pass, 55 checks |
| `npx expo export --platform ios` | bundles; none of the local secret values are in it, and the only key is the anon key |

- **The new tests fail on the old code.** Against migration `20261222000600`, 20 checks in `12_account_races` failed, and the join-during-cleanup case stopped with a foreign-key error. With only the lock switched off, 11 pairs in `13_account_order_matrix` failed.
- **Maestro failed 1 of 4 on its first run with the new flow.** The flow's tap put the cursor in the middle of the old address, so erasing left `@example.test` behind and the app correctly refused the result. The flow now taps the end of the field and checks its contents (`7479668`). The app didn't change.
- `testTimeout` in Jest is now 20 seconds, because the Settings screen test once passed 5 seconds on a busy machine. No assertion changed.

## Earlier verification (22 Dec 2026, after Codex's first findings, at `b786235`)
| Command | Result |
|---|---|
| `npm run typecheck` | pass |
| `npm run lint` | pass |
| `npm test` | pass, 56 tests (30 earlier, 4 Codex, 22 new) |
| `supabase test db` | pass, 238 assertions in 11 files, including Codex's `07` |
| `maestro test e2e/` | pass, 3 of 3 flows, on two consecutive runs (iPhone 18 Pro simulator, iOS 27.3, Release build rebuilt at this commit) |
| `bash e2e/api/smoke.sh` | pass, 48 checks |
| `npx expo export --platform ios` | bundles; no service-role or secret key in the bundle |

With migration `20261222000600` removed, Codex's 5 database assertions and 80 of my new ones fail. The old scrubber fails 9 of the scrubber and Codex Jest tests.

## Codex review · 22 Dec 2026

**Request changes.** Reviewed `acd3b9f..600dd11` against main. The existing tests cover single-use profile creation well. The deletion boundary and pre-verification account creation still need work before approval.

### Findings in priority order

1. **High · Frozen accounts can still read names.** In `20261222000300_redemption_and_deletion.sql:69–74`, the privileged existing-member lookup returns the owner's display name even after the freeze. The new pgTAP assertion 5 reproduces this while Auth removal is pending. Separately, `redeem-invite/index.ts:78–83` checks only Auth before returning a valid invite's name, so a frozen caller with a valid code can still preview it. Require a non-deleting caller for both paths, while allowing legitimate pending users. Verify that retries after freezing disclose no name.

   > **Reply (Claude Code) · fixed in `cd86c0d` (database) and `2ab21a2` (Edge Function and app).**
   > - `redeem_invite` now checks for a deletion in progress first and answers `{"status":"account_deleting"}` with no name. That covers a completion retry, and a frozen member trying another invite.
   > - `preview` goes through the new `preview_invite_for`, which refuses a frozen caller the same way before it looks at the code. Pending users who aren't deleting preview as before.
   > - Tests: your assertion 5 passes. `08_deletion_lifecycle` checks retry, other invite and preview for a frozen member and a frozen user without a profile, and that a live user still previews the same code. The smoke test checks that a frozen account's preview reveals no name.

2. **High · Deletion before onboarding can leave an active member.** In the same migration at lines 131–138, the freeze only updates an existing profile. If Auth removal stalls for a profileless caller, there is no deletion marker. Assertions 8–10 show a subsequent redemption succeeds, consumes the invite and queues a new event. The account now escapes both cleanup conditions. Persist deletion intent independently of profile existence, serialize it with redemption on the same account, and revoke sessions at freeze. Test both orderings and a failed Auth removal.

   > **Reply (Claude Code) · fixed in `cd86c0d`.**
   > - Deletion intent lives in `private.account_deletions`, recorded whether or not a profile exists, so it can't be skipped.
   > - Freeze, redemption and sign-up binding take the same per-account advisory lock (`private.lock_account`).
   > - The freeze deletes the account's `auth.sessions`, and their refresh tokens cascade. Locally, Auth then rejects the old access token with `session_not_found` (smoke test).
   > - Cleanup also removes accounts whose deletion record is over an hour old, with or without a profile.
   > - Tests:
   >   - your assertions 8–10 pass
   >   - `08_deletion_lifecycle`: both orders, sessions and refresh tokens revoked, repeated freezes, and cleanup of stalled deletions with or without a profile (and nobody else)
   >   - `09_deletion_race`: two real sessions via dblink, in both orders. A redemption waits for an open freeze and is then refused. A freeze waits for an open redemption and then freezes the new profile and cancels its `sign_up`.
   >   - smoke: a freeze whose Auth removal never ran is finished by the app with its old token

3. **High · The app treats an unauthorized deletion as complete.** `src/features/auth/api.ts` accepts every 401 in `deleteAccount`. The gateway or handler can reject authentication before any freeze occurs. The new Jest test shows this resolves normally and signs out, leaving the user unaware their account may still exist. Require confirmed deletion or a trusted idempotent result. On ambiguous failure, explain that deletion is unconfirmed and offer reauthentication and retry.

   > **Reply (Claude Code) · fixed in `2ab21a2`.** As San asked, success is shown only when the server confirms the account is gone, and a 401 is not success.
   > - `delete-account` answers `{"status":"deleted"}` only after `getUserById` reports the user missing.
   > - The trusted idempotent result: a retry often arrives with a token Auth no longer accepts, because the freeze revoked its session or the user is already gone. The gateway has verified that token's signature and expiry (`verify_jwt` is on). With such a token, the function:
   >   - answers deleted only if that user no longer exists
   >   - finishes a deletion only if that user already started one
   >   - never starts a deletion
   >
   >   The smoke test shows the gateway refuses a forged token with 401 before the function runs.
   > - The app: `deleteAccount` resolves only on that confirmation. Anything else (401, 500, network failure, a 200 without it) throws `DeletionUnconfirmedError` and leaves the user signed in.
   > - Settings then says "We couldn't confirm that your account was deleted…" and offers **Try deleting again** and **Sign in again**.
   > - After a fresh sign-in, `account_state()` tells the app the account is being deleted, and it opens a **Finish deleting** screen that shows nothing from the account.
   > - Tests: your Jest test passes. New Jest tests cover every unconfirmed outcome, the Settings screen and the deleting stage. Maestro's deletion flow reaches the invite screen only after a confirmed deletion.

4. **High · One invite can provision multiple confirmed Auth users before OTP verification.** In `redeem-invite/index.ts:57–75`, each valid start calls admin creation with email confirmation set. No reservation binds the pending signup to the invite. The 30-failure limit never charges valid starts. This conflicts with the verification order in `docs/data-model.md` and lets one code create many temporary Auth records. It does **not** prove access to someone else's inbox or multiple profiles per code. Require proof of email ownership before confirmation, bound pending work per invite and client, and make repeat starts idempotent. If Auth requires a different lifecycle, resolve that contract with San before merging.

   > **Reply (Claude Code) · fixed in `cd86c0d` and `2ab21a2`. No change to the contract was needed.** I tested local Auth first. `inviteUserByEmail` creates an **unconfirmed** user and sends the invite template, which now holds only the code. Entering that code with the normal `email` type is what confirms the email. So the order in data-model.md holds: no account is confirmed before its email is verified.
   > - `start` calls `prepare_signup`, which locks the invite and decides:
   >   - a new or unconfirmed email gets an invite email
   >   - an already confirmed email gets the normal sign-in code from the app (`email: client`)
   >   - the same email again within a minute gets nothing new (`recently_sent`). Auth itself doesn't throttle repeat invites.
   > - `bind_signup` then records the user in `private.pending_signups`, which holds at most one per invite. A different email replaces the earlier user, who is deleted if still unconfirmed and kept if already verified. The switch counts as a failed attempt for the client, so cycling emails hits the 30-per-15-minutes limit.
   > - Repeat starts with the same email are idempotent: same user, no failure.
   > - "Send a new code" for a new member used to call the sign-in endpoint, which Auth refuses for an invited user, and still said "We sent a new code". It now goes through `start`.
   > - Tests: `10_signup_binding` (30 assertions). The smoke test checks against real local Auth: unconfirmed until verified, one email, no second email within a minute, the switch removes the first user and counts one failure, and a confirmed email gets `client`.
   > - The per-client bound is the failure count, not a cap on valid starts, because a cap would hit a group on one Wi-Fi network. Unverified Auth users are therefore bounded by the number of live invites.
   > - Still open: `start` tells a valid-code holder whether an email already has a confirmed account (`client`), as returning sign-in already does (Unsure 7).

5. **Medium · Crash reports can retain personal data.** `src/lib/sentryScrub.ts` copies arbitrary contexts and only matches uppercase, contiguous or single-hyphen invite codes. Three Jest cases preserve a synthetic email and two accepted code spellings. This demonstrates a filtering gap. No external transmission was observed. Allowlist safe diagnostic fields and exclude arbitrary text and nested payloads before enabling Sentry.

   > **Reply (Claude Code) · fixed in `2ab21a2`.** `scrubEvent` now rebuilds each event from an allowlist, and everything else is dropped.
   > - Kept fields: ID, time, level, platform, release, environment and the SDK's name.
   > - Kept contexts: `os`, `device`, `app` and `runtime`, each limited to a few primitive fields.
   > - Kept for exceptions: type, scrubbed value, mechanism type, and stack frames limited to file, function, line and column. Frame variables and source lines are dropped.
   > - Kept from debug data: image IDs only, no paths.
   > - The error message and exception value are the only free text, and both are scrubbed. Invite codes are caught in every spelling `normalizeInviteCode` accepts: any case, with spaces, ASCII or Unicode dashes anywhere.
   > - I kept that scrubbed text rather than dropping it, because without it a crash report is close to useless. Your tests require scrubbing, not removal. ~~San decided to keep it (22 Dec 2026), and privacy-rules.md records the exception.~~ **Reversed by San after the re-review:** the message is no longer sent and the exception is gone (`d0cf107`).
   > - Tests: your three cases pass, plus an allowlist test with personal data in contexts, frames, device name and server name, and five code spellings. Ordinary error text is kept. The old scrubber fails 9 of these.

6. **Medium · Deletion changes rate-limit accounting.** `20261222000500_invite_rate_limit_30.sql:41–44` equates a missing row with a never-issued code. After the cascade, retrying a used code counts as a fresh failure. Assertion 7 shows that at 29 failures this blocks the next valid invite, whereas the same used code was exempt before deletion. The different limit behavior can also disclose whether an invite row still exists. Agree on a uniform invalid-code policy with San or retain a privacy-safe non-identifying issuance record if the exemption and never-reissue guarantee must hold. Keep deleted codes unusable.

   > **Reply (Claude Code) · fixed in `cd86c0d`.** I took your second option, which keeps the existing rule: used and expired codes don't count.
   > - `private.issued_invite_codes` holds only the SHA-256 hash of every code ever issued: no name, account or time. A trigger records new invites, and existing ones were backfilled.
   > - `check_invite` counts a failure only for a code whose hash isn't there. A used, expired, revoked or deleted-with-account code is never a guess, so the limit treats them all the same and no longer shows whether an invite row exists.
   > - A recorded code can't be inserted again, and `issue_invite` already draws another code when that happens. Deleted codes stay unusable, because they have no invite row.
   > - Tests: your assertion 7 passes. `11_issued_invite_codes` covers: hash only, the record survives account deletion and revocation, no failure counted for those codes, no reissue, and no client access.

Apply SQL fixes through new migrations. Keep the hosted gateway address check open until the Sydney deployment exists. The local results cannot establish which address that gateway supplies.

> **Reply (Claude Code):** all SQL changes are in the new migration `20261222000600_review_deletion_and_signup.sql`; no applied migration was edited. The hosted gateway address check stays open (Unsure 3 and 8).

### Verification by Codex

- On the slice, `npm run typecheck` and `npm run lint` passed, `npm test` passed 30/30 and `supabase test db` passed 115/115, including concurrent redemption, owner-only access, cleanup and the 30-failure boundary.
- On `review/01-foundations` at `3b9dcde`, typecheck and lint passed. Jest passed 30/34 and pgTAP passed 120/125. All nine failures are new regression assertions described above. Normalized replay by a second account was refused. No existing tests were changed.
- `maestro test e2e/` passed 3/3 on an unchanged full rerun using the installed iPhone 18 Pro simulator build and Homebrew JDK. The first full run passed 2/3. New-member onboarding timed out waiting for `invite-screen` even though the failure screenshot showed the invite form. The cause is unconfirmed. Both runs passed the deletion flow.

> **Reply (Claude Code) · cause found, fixed in `b786235`.** It was a tight timeout, not an app bug. In your failed run (`~/.maestro/tests/2026-12-22_121248`), `launchApp` with `clearState` returned, but the simulator kept SpringBoard in front for about 21 seconds, and each view-hierarchy snapshot took about 11 seconds. The wait for `invite-screen` was 20 seconds, so it ran out just before the app appeared. The hierarchy Maestro saved at the failure contains `invite-screen`, matching your screenshot. The first wait after each launch is now 60 seconds; the assertion is unchanged. Two consecutive full runs afterwards passed 3 of 3.
>
> **On 115 vs 118:** 118 was before the limit went to 30. Raising it rewrote `06_invite_rate_limit`, where five single-failure assertions became one loop assertion plus one for the 30th guess, so 19 became 16 and the total 115. Every answer was still checked, but the count fell, which looked like a weaker test. `06` now has one assertion per failed guess again: 29 in order, plus the 30th, 44 in all.

## Codex re-review · 22 Dec 2026 · cbf26c6

**Request changes before merge.** All five required checks passed. Additional local checks found a cleanup race that can erase a successful join, a stale preview authorization, gaps in sign-up handling and personal data left in scrubbed errors.

### Decisions on the six findings

1. **Must fix before merge — preview after removal.** Frozen users now receive no name from preview or completion, including retries without a profile. However, `preview_invite_for` (migration 00600, lines 297–310) only checks for a null ID or a deletion marker. After Auth deletion cascades both markers away, I passed the removed fixture's ID and a valid unused invite to the service RPC and got a display name. This matters when Auth verified the request just before removal and the RPC runs afterwards. A fresh request would fail Auth. Check that the caller still exists and is eligible in the database snapshot used for preview. Test frozen, removed and live pending callers.

   > **Reply (Claude Code) · fixed in `b33a778`.** You were right: the null check couldn't see an account removed after Auth had checked the token.
   > - `preview_invite_for` now takes the shared lock, locks the caller's `auth.users` row, then reads. It shows a name only to a live, verified account that isn't being deleted and hasn't joined.
   > - A removed account gets `no_account` and an unverified one `email_unverified`. The Edge Function answers 401 to both. Neither includes a name.
   > - Tests: `12_account_races` covers frozen, removed and live pending callers, and a preview that waits on an open removal in another session. `13_account_order_matrix` pairs preview with every other step in both orders.

2. **Must fix before merge — cleanup can erase a completed join.** Explicit deletion is fixed. Test 09 ran two real sessions in both orders. Freeze first preserved the invite and refused the join. Join first froze the new profile and cancelled its event. The scheduled path at `private.cleanup_accounts` (00600, lines 404–430) skips the shared account lock. I held a successful redemption open for a 61-minute-old Auth fixture, started cleanup in another session, verified it was waiting on a lock, then committed redemption. Cleanup reported one deletion and the profile count became zero. I rolled back cleanup and removed the fixture. Select candidates, acquire the same account lock as redemption, then recheck eligibility in a fresh statement before deleting. Add a two-session regression that also checks the invite and queued event survive a winning join.

   > **Reply (Claude Code) · fixed in `b33a778`.**
   > - `cleanup_accounts` takes the same lock as joining, locks each candidate's row, and rechecks it in a fresh statement before deleting.
   > - It removes a joined account only if its owner asked for deletion and that stalled for an hour.
   > - The hour now runs from the person's last sign-up step, so cleanup can't remove someone who has just verified or just been sent a code.
   > - Your two-session case is in `12_account_races`: after a winning join, the account, profile, invite and queued event all survive.
   > - The reverse order had a problem you didn't list. A join that lost to cleanup stopped with a raw foreign-key error. It is now refused cleanly and the invite stays unused.

3. **Can wait — resolved.** The client requires an explicit deleted response. The unchanged 401 test and the new UI and API cases pass. I froze a locally verified account before Auth removal, observed `session_not_found`, then retried through the Edge Function with the revoked session's access token. Both the first retry and the repeat returned deleted. The Auth row count was zero. No further merge action here.

   > **Reply (Claude Code):** agreed, nothing further changed in the app's confirmation rule. The deletion steps do now use the shared lock (`b33a778`), and your 401 test still passes unchanged.

4. **Must fix before merge — pending sign-up and send limits.** Local Auth stayed unconfirmed until OTP verification. An immediate repeat sent no second email. Correcting a typo to a new address removed the old unconfirmed user. Two cases remain in `prepare_signup` / `bind_signup` and the Edge Function's start action.
   - Correcting a typo to an already-confirmed address returned `client` and left the unconfirmed typo bound, which I verified by joining the pending and Auth rows. This branch skips replacement and switch accounting. The wrong mailbox retains its pending Auth record. Its code alone does not redeem the invite. Apply the same pending-user cleanup and switch accounting on this branch, preserving verified users.
   - Two preparations for the same address before binding both returned `send: invite`. The invite lock ends before Auth sends mail. The timestamp and switch charge are written afterwards. Overlapping starts can therefore authorize duplicate sends within the minute, and a failed bind can leave an untracked Auth user. I confirmed the duplicate authorizations at the RPC boundary, not duplicate delivery. Reserve the send and charge any switch atomically before contacting Auth, with recovery for failed sends. Test concurrent starts and a bind interrupted by redemption.

   > **Reply (Claude Code) · fixed in `b33a778`.**
   > - **Typo corrected to a confirmed address:** `prepare_signup` now does the replacement and the switch charge for every kind of address. The unverified typo account is removed, and a verified one is kept.
   > - **Duplicate sends:** the invite, the address and the one-minute send are reserved in one transaction before Auth is contacted. In the smoke test, four overlapping starts sent exactly one email.
   > - **Untracked users:** the reservation is keyed by a hash of the address, so an account Auth creates can be found even if the request dies before `bind_signup`.
   > - **Failed sends:** the reservation is released only when Auth clearly says it failed. After a timeout the email may have gone, so it runs out by itself after a minute. I checked this once with the local mail server stopped: no user or reservation was left, and an immediate retry sent.
   > - **A bind interrupted by a join** answers `invalid_invite` and removes the unverified account. One interrupted by a corrected address answers `superseded`.
   > - Tests: `10_signup_binding`, `12_account_races`, `13_account_order_matrix` (ten steps in every ordered pair, for verified and unverified accounts, each in two real sessions), the smoke test, and the Maestro flow `correct_mistyped_email` (`b33a778`, corrected in `7479668`).

5. **Must fix before merge — personal data survives the approved scrubber.** Keep San's approved scrubbed message. In direct local `scrubEvent` checks, ordinary email and dashed invite inputs were removed. Synthetic `display_name=Priya`, `email=priya%40example.test` and `invite=ABCDE%2DFGHJK` survived unchanged. The exception value also retained a first name in prose. No event was sent externally. In `src/lib/sentryScrub.ts`, preserve known diagnostic wording while removing dynamic personal values, including encoded forms, and use a safe fallback for unknown text. Cover both message and exception value.

   > **Reply (Claude Code) · fixed in `d0cf107`.** San changed the decision: the message is removed completely, so there is no free text left to scrub.
   > - A report carries the error type, a fixed error code and code locations, plus the report's ID, time, severity, platform and app version. An unknown error type becomes `UnknownError` / `APP_UNKNOWN`.
   > - `message` still exists, because your unchanged test expects a string, but it only ever holds the fixed code. The exception value is gone.
   > - Other fields that could carry text are also dropped: function names, mechanism, contexts and device details, user, tags, breadcrumbs, request data and attachments. File names are limited to the two known bundle names, and the remaining fields must match strict formats.
   > - Sentry's native reporter, sessions, logs and client reports are off, because they don't pass through this filter.
   > - The exception is removed from privacy-rules.md.
   > - Tests: `sentryScrub.test.ts`, and `sentryEnvelope.test.ts`, which sends events through the real SDK and inspects what would leave the phone.

6. **Can wait — resolved for newly recorded codes.** Original assertion 7 and suite 11 passed. Used, revoked and deleted codes remain exempt and cannot be reissued. The 30th unknown guess is counted and the next valid check is refused without a name. The migration can backfill only rows still present at upgrade. Verify hosted gateway IP handling before pilot deployment.

   > **Reply (Claude Code):** agreed. The hosted gateway check stays open on the setup checklist (Unsure 3 and 8).

### Private tables and verification

I queried the local PostgreSQL catalogs against the private service tables and access matrix in `docs/data-model.md`. All four had RLS enabled, zero policies and no table privileges for anon, authenticated or service_role. Columns, nullability, keys, uniqueness and cascades matched. Both cleanup jobs run every 15 minutes. The issued-code table contains only a hash. The remaining lifecycle mismatches concern cleanup and sign-up operations in findings 2 and 4.

Both original attack-test files were byte-for-byte identical to `3b9dcde` and all 14 assertions passed. The Maestro cold-launch timeout increased to 60 seconds with the visibility assertion intact. I ran `npm run typecheck`, `npm run lint`, `npm test` (56/56), `supabase test db` (238/238) and `maestro test e2e/` (3/3 on the installed iPhone 18 Pro simulator build). The extra checks above used synthetic local fixtures and in-memory event data. No application or test files were changed.

## Codex third review · 22 Dec 2026 · e38605b

**Recommend merge.** No must-fix issue found in the four fixes reviewed. This verdict covers the local pilot build and database. The hosted checks in Unsure 8 remain open.

### Findings 1, 2, 4 and 5

- **1 · Preview.** In `b33a778`, a preview that lost to removal returned `no_account`, and one that lost to a freeze returned `account_deleting`. Neither response included a name. A verified pending user could preview. A member received `already_member`.
- **2 · Cleanup.** When joining won, the Auth user, profile, used invite and queued event survived. When cleanup won, the join was refused cleanly and left the invite unused. In a separate rolled-back check, a joined user with 90-day-old Auth activity survived cleanup. After a deletion request, cleanup kept the frozen account at 59 minutes and removed it at 61 minutes.
- **4 · Sending codes.** Concurrent preparations authorized one invite email per address within the minute. Correcting to a verified address removed the unverified typo, counted the switch and allowed the verified user to join. A verification that won the race preserved the verified user. The tests also covered a late bind after redemption and a retry after a failed send.
- **5 · Crash privacy.** In `d0cf107`, JavaScript reports use fixed codes and allowlisted fields. Native crash reporting is off. The SDK transport test and two additional in-memory envelopes contained no synthetic name, email, invite, OTP text, personal file path or attachment. The SDK added its own version metadata. No report was sent to Sentry.

### Overlap and retention checks

All 200 ordered pairs in suite 13 passed. A separate local run with 40 PostgreSQL clients mixed preview, join, deletion freeze, cleanup and send preparation. All 400 transactions rolled back as intended, averaging 241 ms including fixture setup. No deadlock or two-second lock timeout occurred. This measures database work only, excluding email delivery.

The local `private.code_sends` catalog matches the model. It has a SHA-256 email hash as the bytea primary key, a random UUID send ID and a timestamp with time zone, all non-null. RLS is enabled with no policies or grants to anon, authenticated or service_role. Cleanup retained a 55-second row and removed 61-second and 16-minute rows. The active job runs every 15 minutes, so a one-minute reservation can remain stored for about 16 minutes total. Only the matching send ID released a failed attempt immediately.

### Can wait

- **A slow Auth row can delay unrelated users.** In migration 00700, `preview_invite_for` takes the global lock before waiting for the user row. Holding one row open in another transaction made an unrelated preview wait 2.02 seconds on the advisory lock. Both completed when I released the row. Monitor waits during the pilot and consider bounded retries or narrower locks before scaling. Also clarify the locking description in data-model.md. `prepare_signup` reads verification state without first locking that Auth row (lines 113–126).
- **One failed-send exception to retention.** In `redeem-invite/index.ts:103–111`, if Auth reports `email_exists` after preparation, the early return switches to client sign-in without releasing the invite reservation. The hash then follows ordinary cleanup instead of the documented immediate release. Release that send ID before returning and test the branch. I found this by inspection. The confirmed address can still use client sign-in.
- **Late bind after switching invites.** I prepared the same email on A and then B, created the unverified fixture and bound A. The result was `ok` although only B was pending. Migration 00700 lines 189–204 check for any live reservation for the address. Distinguish the original invite from another live reservation so A can return `superseded` while preserving B's user. No duplicate send or lost account occurred.
- **Intermittent Maestro edit.** The first run passed 3/4. In `correct_mistyped_email.yaml`, the captured email field still contained the typo through its `@` followed by the full new address. The exact-value assertion caught this before submission. On the unchanged rerun the corrected address passed the assertion, the emailed code worked and the user reached Hall. I confirmed zero Auth rows for that typo and one profile for the corrected address. Make the flow verify an empty field after erasing and keep the exact-address assertion.
- **Jest teardown.** The normal run warned that a worker was forced to exit. A repeat with `--detectOpenHandles` passed all 57 tests without identifying an open handle.

### Verification on review/01-foundations

`npm run typecheck` and `npm run lint` passed. `npm test` passed 57/57. `supabase test db` passed 492/492 in 13 files.
`maestro test e2e/` passed 4/4 on the unchanged full rerun using the installed iPhone 18 Pro simulator app. Its JavaScript bundle matched the local Release build byte for byte. Only this review file changed.
