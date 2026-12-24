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
RESULTS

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
