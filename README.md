# TrayDaye

Pilot app for new dental graduates. See AGENTS.md for the rules and docs/spec.md for scope.

## Local setup

Needs Node 22, Docker, the Supabase CLI, Xcode with an iOS Simulator runtime (for the iOS build and
Maestro), Java, and Maestro.

```sh
npm install
supabase start                      # local Postgres, Auth, Edge Functions and Mailpit
cp .env.example .env.local          # then fill in from `supabase status`:
                                    #   EXPO_PUBLIC_SUPABASE_URL=http://127.0.0.1:54321
                                    #   EXPO_PUBLIC_SUPABASE_ANON_KEY=<ANON_KEY>
                                    #   EXPO_PUBLIC_SENTRY_DSN=<optional; Sentry stays off without it>
npm run ios                         # builds and runs the development build (com.traydaye.app)
```

Sign-in emails don't leave your machine locally. Read the 6-digit code in Mailpit at
http://127.0.0.1:54324.

### Issuing an invite

In Studio (http://127.0.0.1:54323) > SQL editor. Local only: no real member joins the hosted app
until open sign-up is live.

```sql
select private.issue_invite('Alex', now() + interval '30 days');  -- returns the code to send
```

The name is the member's first name (1 to 30 letters). Members can't change it in the app.

`supabase/seed.sql` also creates 200 local-only test invites for the Maestro flows
(`E2ETEST222` and up, name "Tester"). `supabase db reset` restores any that have been used.

## The Gemini key

The privacy check needs a paid-tier Gemini key in `supabase/functions/.env`, which git ignores:

```sh
GEMINI_API_KEY=<key>
# GEMINI_MODEL=<model>   optional; the default is in supabase/functions/_shared/gemini.ts
```

Without a key, photos count as unchecked: private, and deleted after 24 hours. Never put the key in
the app, a log or a commit.

## Test builds

The simulator has no camera, so Maestro needs a simulator Release build with a made-up tray picture
in its place. `metro.config.js` refuses to make a build for a phone or TestFlight with it.

```sh
EXPO_PUBLIC_TEST_CAMERA=on npx expo run:ios --configuration Release
```

## Checks

```sh
npm run typecheck
npm run lint
npm test
supabase test db
maestro test e2e/        # needs the app installed on a booted iOS Simulator; see docs/reviews/slice-01.md
node e2e/api/migrations.mjs   # new migrations against a scratch database with existing members and trays
node e2e/api/trays.mjs        # saving, checking, viewing and deleting trays on the local stack, about four minutes
bash e2e/api/smoke.sh         # optional: API-level sign-up and deletion against the local stack
```

`trays.mjs` and Maestro need the functions started with a made-up Gemini, so that no test sends a
photo to Google. `trays.mjs` refuses to run without it:

```sh
supabase functions serve --env-file e2e/fake-gemini.env
node e2e/fake-gemini.mjs      # for Maestro only; stop it before trays.mjs, which has its own
```

To test the real check on your own sample photos (`safe/` and `risky/` in
`~/Documents/traydaye-samples`; never commit them):

```sh
node scripts/check-samples.mjs
```
