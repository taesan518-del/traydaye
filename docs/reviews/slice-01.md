# Slice 01 review request: project foundations and invite-only sign-in

Branch `taesan518-del/slice/01-foundations`. Ready for Codex.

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

**Database** (five new migrations, `supabase/migrations/20261222000*`):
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
  - Auth users with no profile after an hour (abandoned sign-ups)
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
11. **Bundle ID `com.traydaye.app`** is a placeholder. San should confirm it before any TestFlight build.
12. **Edge Functions aren't typechecked.** Deno isn't installed, and `tsconfig.json` excludes them. ESLint covers them, and the smoke script exercises them.
13. The concurrency test commits through dblink with the local default password. It uses random IDs and cleans up after itself.
14. **(After Codex's review) Retrying a deletion relies on the gateway's `verify_jwt` for `delete-account`.** A forged token could at worst finish a deletion its user already started, or be told a nonexistent user is deleted. It can't start one. The hosted project must keep `verify_jwt` on for this function. Testing that is a launch requirement (Unsure 8).
15. **(After Codex's review) Four private service tables aren't in data-model.md:** `invite_failures`, `issued_invite_codes`, `account_deletions` and `pending_signups`. None is readable by clients, and none stores names, emails or raw IPs. **Resolved:** San said yes, and data-model.md now lists them under "Private service tables" and in the access matrix.

## Verification (22 Dec 2026, after Codex's findings, at `b786235`)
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
   > - I kept that scrubbed text rather than dropping it, because without it a crash report is close to useless. Your tests require scrubbing, not removal. **San decided to keep it (22 Dec 2026)**, and privacy-rules.md records the exception.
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

2. **Must fix before merge — cleanup can erase a completed join.** Explicit deletion is fixed. Test 09 ran two real sessions in both orders. Freeze first preserved the invite and refused the join. Join first froze the new profile and cancelled its event. The scheduled path at `private.cleanup_accounts` (00600, lines 404–430) skips the shared account lock. I held a successful redemption open for a 61-minute-old Auth fixture, started cleanup in another session, verified it was waiting on a lock, then committed redemption. Cleanup reported one deletion and the profile count became zero. I rolled back cleanup and removed the fixture. Select candidates, acquire the same account lock as redemption, then recheck eligibility in a fresh statement before deleting. Add a two-session regression that also checks the invite and queued event survive a winning join.

3. **Can wait — resolved.** The client requires an explicit deleted response. The unchanged 401 test and the new UI and API cases pass. I froze a locally verified account before Auth removal, observed `session_not_found`, then retried through the Edge Function with the revoked session's access token. Both the first retry and the repeat returned deleted. The Auth row count was zero. No further merge action here.

4. **Must fix before merge — pending sign-up and send limits.** Local Auth stayed unconfirmed until OTP verification. An immediate repeat sent no second email. Correcting a typo to a new address removed the old unconfirmed user. Two cases remain in `prepare_signup` / `bind_signup` and the Edge Function's start action.
   - Correcting a typo to an already-confirmed address returned `client` and left the unconfirmed typo bound, which I verified by joining the pending and Auth rows. This branch skips replacement and switch accounting. The wrong mailbox retains its pending Auth record. Its code alone does not redeem the invite. Apply the same pending-user cleanup and switch accounting on this branch, preserving verified users.
   - Two preparations for the same address before binding both returned `send: invite`. The invite lock ends before Auth sends mail. The timestamp and switch charge are written afterwards. Overlapping starts can therefore authorize duplicate sends within the minute, and a failed bind can leave an untracked Auth user. I confirmed the duplicate authorizations at the RPC boundary, not duplicate delivery. Reserve the send and charge any switch atomically before contacting Auth, with recovery for failed sends. Test concurrent starts and a bind interrupted by redemption.

5. **Must fix before merge — personal data survives the approved scrubber.** Keep San's approved scrubbed message. In direct local `scrubEvent` checks, ordinary email and dashed invite inputs were removed. Synthetic `display_name=Priya`, `email=priya%40example.test` and `invite=ABCDE%2DFGHJK` survived unchanged. The exception value also retained a first name in prose. No event was sent externally. In `src/lib/sentryScrub.ts`, preserve known diagnostic wording while removing dynamic personal values, including encoded forms, and use a safe fallback for unknown text. Cover both message and exception value.

6. **Can wait — resolved for newly recorded codes.** Original assertion 7 and suite 11 passed. Used, revoked and deleted codes remain exempt and cannot be reissued. The 30th unknown guess is counted and the next valid check is refused without a name. The migration can backfill only rows still present at upgrade. Verify hosted gateway IP handling before pilot deployment.

### Private tables and verification

I queried the local PostgreSQL catalogs against the private service tables and access matrix in `docs/data-model.md`. All four had RLS enabled, zero policies and no table privileges for anon, authenticated or service_role. Columns, nullability, keys, uniqueness and cascades matched. Both cleanup jobs run every 15 minutes. The issued-code table contains only a hash. The remaining lifecycle mismatches concern cleanup and sign-up operations in findings 2 and 4.

Both original attack-test files were byte-for-byte identical to `3b9dcde` and all 14 assertions passed. The Maestro cold-launch timeout increased to 60 seconds with the visibility assertion intact. I ran `npm run typecheck`, `npm run lint`, `npm test` (56/56), `supabase test db` (238/238) and `maestro test e2e/` (3/3 on the installed iPhone 18 Pro simulator build). The extra checks above used synthetic local fixtures and in-memory event data. No application or test files were changed.
