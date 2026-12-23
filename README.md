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

## Test builds

Maestro needs a Release build with the slice 02a photo library picker, which stands in for the
camera. A build made without the variable, such as the pilot's, has no picker.

```sh
EXPO_PUBLIC_TEST_PHOTO_LIBRARY=on npx expo run:ios --configuration Release
```

## Checks

```sh
npm run typecheck
npm run lint
npm test
supabase test db
maestro test e2e/        # needs the app installed on a booted iOS Simulator; see docs/reviews/slice-01.md
node e2e/api/trays.mjs   # optional: saving, viewing and deleting trays against the local stack, about two minutes
bash e2e/api/smoke.sh    # optional: API-level sign-up and deletion against the local stack
```
