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

**Database** (three new migrations, `supabase/migrations/20261222000*`):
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
- `private.cleanup_accounts`, run by pg_cron every 15 minutes, removes:
  - Auth users with no profile after an hour (abandoned sign-ups)
  - deletions that stalled more than an hour after the freeze

**Edge Functions:**
- `redeem-invite`, with actions `check`, `start`, `preview` and `complete`. The user ID always comes from the verified JWT, never the body. Missing, used and expired codes all give `invalid_invite`.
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
4. Node 22, Java and Maestro installed locally. San installed Xcode.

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

- **pgTAP** (`supabase test db`, 98 assertions, all passing):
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
  - `04_account_deletion`, 13 assertions: freeze, outbox cancellation, cascades, old code refused after deletion, cleanup job and schedule.
  - `05_invite_concurrency`, 6 assertions: **two real concurrent sessions** (via dblink) redeem the same code. The second waits on the lock and is refused, and exactly one profile is created.
- **Jest** (`npm test`, 24 tests, all passing):
  - validation: invite code, email, one-time code
  - `authStage` routing
  - Sentry scrubbing
  - an RNTL test of the invite screen: malformed and server-refused codes are refused, a valid code moves on, and the offline message shows
- **Maestro** (`e2e/`):
  - `new_member_reaches_hall`
  - `invalid_invite_refused`
  - `delete_account`: acceptance 2, including "signing in again asks for an invite"
  - Helper scripts read a free seeded invite and the code from Mailpit.
  - **Not yet run:** see Verification.
- **API smoke** (`bash e2e/api/smoke.sh`, 27 checks, all passing): the whole sign-up and deletion path against the local Edge Functions and Auth.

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
1. **Auth users are created already confirmed** in `start`. With public sign-up off, Auth refuses to email a code to an unconfirmed user (`signup_disabled`). Nobody has a password, so the only way to get a session is the emailed code. Holding a session still proves the email, and no profile exists until `complete`. Someone with a valid code can create Auth users for other people's emails. They can't sign in as them, and cleanup removes those users after an hour.
2. **`redeem-invite` has `verify_jwt: false`.** Its signed-out actions are public by design (the anon key is public anyway), and it checks the JWT itself for `preview` and `complete`. This lets the Maestro scripts run without a key in the repo.
3. **No rate limit on invite checks.** Codes have 31^10 ≈ 8 × 10^14 combinations. data-model.md requires rate limits only for friend codes. Should I add a per-IP limit?
4. **Not done at redemption yet:** starter outfit items and the founding sunglasses. The tables come with the avatar slice, which must also give them to members who already exist. Each profile does get its friend code now.
5. **Account deletion doesn't yet** purge Storage, tally reports or delete the PostHog person. Nothing exists to purge or tally, and nothing is sent to PostHog. The comment in `delete-account` says these must land before those slices ship.
6. **`sign_up` before the pilot starts.** analytics-events.md says no events are sent outside 18 Jan to 15 Feb 2027. A member who signs up before 18 January gets a `sign_up` row that would never be sent, so they'd be missing from "eligible members". The emitter slice needs San's decision on this.
7. **Returning sign-in reveals whether an email has an account.** Auth answers `otp_disabled` for unknown emails, and the app shows "no account, you need an invite". This matches acceptance 2, but it is account enumeration. It doesn't happen on the invite path.
8. **Hosted project.** `config.jsonc` only configures the local stack. Before the phone pilot, the hosted Sydney project needs:
   - public sign-up off
   - the email template
   - SMTP
   - function JWT settings
   - pg_cron
   - deployed functions

   `.env.local` currently points at the local stack. Should I set up the hosted project next?
9. Cleanup deletes `auth.users` rows directly in SQL rather than through the Auth admin API. The cascades do the rest.
10. **Display names** must be 1 to 30 letters, Unicode allowed, as data-model.md says. That rejects names like "Mary-Jane" or "D'Arcy".
11. **Bundle ID `com.traydaye.app`** is a placeholder. San should confirm it before any TestFlight build.
12. **Edge Functions aren't typechecked.** Deno isn't installed, and `tsconfig.json` excludes them. ESLint covers them, and the smoke script exercises them.
13. The concurrency test commits through dblink with the local default password. It uses random IDs and cleans up after itself.

## Verification (22 Dec 2026)
| Command | Result |
|---|---|
| `npm run typecheck` | pass |
| `npm run lint` | pass |
| `npm test` | pass, 24 tests |
| `supabase test db` | pass, 98 assertions |
| `maestro test e2e/` | **not run yet.** The Mac had no iOS Simulator runtime while I built this. Xcode was installed during the slice, but its licence hadn't been accepted yet (`sudo xcodebuild -license accept`) |
| `bash e2e/api/smoke.sh` | pass, 27 checks |
| `npx expo export --platform ios` | bundles; no service-role key in the bundle |
