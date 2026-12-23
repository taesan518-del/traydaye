# TrayDaye: agent instructions

## What this is
TrayDaye is a mobile app for new dental graduates, tested in a four-week pilot (18 Jan to 15 Feb 2027) with up to 100 users. Anyone with the TestFlight link can join. A user photographs their tray set-up before the patient arrives, keeps it as a private log or shares it with friends, and sees friends' avatars holding their latest shared tray in a hall.

docs/spec.md is the source of truth for scope. If a task asks for something not in it, stop and ask San.

**Open sign-up replaces invites** (San, 23 Dec 2026). The order is: privacy check, then the open sign-up slice, then the friends slice (search, requests and the welcome offer), all before launch. Until the open sign-up slice is merged, the code keeps using invites, and other slices leave that in place.

## Stack
- Expo, current stable SDK as pinned in package.json (do not upgrade), TypeScript strict, Expo Router.
- Supabase, Sydney region: Postgres with row-level security on every table, Auth, private Storage buckets, Edge Functions.
- Privacy check: Gemini on the paid tier, called only from the Edge Function privacy-check.
- PostHog (only the events in docs/analytics-events.md), Sentry, Expo Notifications.
- Tests: Jest and React Native Testing Library for app logic, pgTAP (supabase test db) for database rules, Maestro for end-to-end flows.

## Folder layout
app/ screens (Expo Router) | src/features/<feature>/ | src/lib/ | supabase/migrations/ | supabase/functions/ | supabase/tests/ | e2e/ | docs/

## Commands
npm run typecheck | npm run lint | npm test | supabase test db | maestro test e2e/
A task is not done until all of these pass.

## Rules that must never be broken
1. No secret keys in the app. It holds only the Supabase anon key. Gemini and service-role keys live in Edge Function secrets.
2. Every table has row-level security, with a pgTAP test proving that a signed-out user, a non-friend and a blocked user cannot read private rows.
3. Photos live in private buckets and are served only by short-lived signed URLs.
4. Nobody but the owner sees a photo until the privacy check returns safe. If the check errors or times out, the photo stays private.
5. Before upload, resize photos to 1080 px square and strip location and other metadata.
6. Camera only. No gallery uploads in the pilot.
7. No field anywhere stores patient information.
8. Database changes only through new migration files. Never edit an applied migration.
9. No new library without a reason written in the review request.
10. Build open sign-up only in the open sign-up slice, and member search only in the friends slice, as docs/spec.md describes them. Nobody becomes friends automatically.
11. Do not build: Explore, "add me" links, extra privacy settings, comments, in-app purchases, AI instrument recognition, live hall movement, automatic achievements.
12. Pilot members keep their accounts, trays, totals and friends when the app is released. The App Store release uses the same bundle ID (`com.traydaye.app`) and the same hosted Supabase project as the pilot.
13. No real member joins the hosted app until open sign-up is live. From the first real member on, never reset or replace the hosted database. Every migration must keep existing member data, and be tested against a database that already has members and trays.
14. Upload a new TestFlight build before the current one reaches 90 days.

## Working agreement
- One slice per branch, slice/NN-short-name, in small commits.
- Claude Code builds. Codex reviews and tests. San approves and merges.
- Codex writes findings in docs/reviews/slice-NN.md and its tests on review/NN. It does not edit docs or code on main; Claude Code applies or answers each finding.
- Never skip, delete or weaken a test to make it pass.
