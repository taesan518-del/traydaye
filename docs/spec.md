# TrayDaye pilot spec

Pilot: 18 Jan to 15 Feb 2027, up to 100 people, aimed at recently graduated dentists. Anyone with the TestFlight link can join, and TestFlight's tester cap sets the limit.
Question it answers: will new graduates keep logging and sharing tray set-ups without being chased?

## In the pilot build
- Open sign-up: email, emailed 6-digit code, full name and a unique username
- Member search, friend requests, and San offered as a first friend
- Simple avatar with a few starting outfits, plus the founding sunglasses for every pilot member
- Camera with the reminder "Set-ups only, before the patient comes in"
- Two buttons: Log (private) and Log & share
- Privacy AI check on every photo (faces, screens, names, X-rays); nothing is shared until it passes, and failing photos are deleted
- Private log: a month calendar of trays, total trays, total weeks logged, and simple counts by procedure category
- Friends feed with the Bite reaction (outline molar that becomes a bitten, filled tooth)
- Static hall: friends' avatars hold their latest shared tray, a "new" marker, real waves only
- Hidden achievements awarded by San by hand, each unlocking one outfit item
- Report, delete, block, and account deletion in the app. Report, block and account deletion must work before launch
- Analytics events: sign-up, log, share, hall visit, wave, Bite
- Sounds and haptics on posting, the Bite tap and hall interactions
- iPhone home-screen widget of friends' latest trays, built last and dropped if unfinished by 11 January

## Not in the pilot
Explore, "add me" links, automatic friendships, extra privacy settings, cosmetic shop, profile themes, gallery uploads, long captions, AI instrument identification, advanced stats and recaps, comments, catch-up mode, live hall movement, randomised gestures, automatic achievement engine, full moderation tools, dashboards, in-app purchases.

## From pilot to App Store
San's decision, 23 Dec 2026. Pilot members keep their accounts, trays, totals and friends when the app is released.
- The App Store release uses the same bundle ID, `com.traydaye.app`, and the same hosted Supabase project as the pilot.
- No real member joins the hosted app until open sign-up is live. From the first real member on, the hosted database is never reset or replaced. Every migration must keep existing member data, and be tested against a database that already has members and trays.
- A new TestFlight build is uploaded before the current one reaches 90 days.
- The existing deletion and photo expiry rules stay the same.
- Whether to measure anything after the pilot is a later decision.

**Before the first TestFlight upload:** register `com.traydaye.app` with Apple.

**Before any real member joins:**
- Test the privacy check on 150 to 200 of San's sample photos, by 31 December 2026, with no risky photo missed. The 20-photo test on 24 December doesn't replace it: all 10 of its risky photos had a screen in view. Include faces, names on paper and X-ray films with no screen. Run `node scripts/check-samples.mjs --full`, and run it again after any change to the model or the prompt.
- Test on the hosted project that late photo uploads are blocked.
- Add the line to the privacy notice that members' data carries over to the released app.

## Slice 02b additions
San's decisions, 23 Dec 2026. As well as the camera and the privacy check, 02b:
- keeps photos that pass the check
- queues the `log` event, following analytics-events.md
- removes the photo library picker completely
- adds a migration test against a database that already has members and trays
- checks on the server that a photo can be displayed
- shows the owner a one-time notice when a photo has been deleted

## Edit a tray slice
San's decision, 23 Dec 2026. A small slice, finished before launch. Members can edit the category and the date of a saved tray. The date can't be in the future. Totals and the calendar update to match.

## Open sign-up and friends
San's decision, 23 Dec 2026.

**Order:** privacy check, then the open sign-up slice, then the friends slice. All are finished before launch on 18 January 2027. **Until the open sign-up slice is merged, the code keeps using single-use invites.**

### Open sign-up slice
1. The person installs the app from the TestFlight link and enters their email.
2. They enter the 6-digit code we email them.
3. They enter their full name (first and last) and choose a username nobody else has.

There is no invite code. Returning members use the first two steps only. The app doesn't check that a member is a dentist.

### Sharing slice
San's decision, 23 Dec 2026.
- Each member can share at most 2 trays a day.
- Private logs are unlimited.

### Friends slice
- **Search:** members find each other by first name, last name, full name or username. The start of a name is enough, so "Min" finds Mina. Results show name, username and avatar.
- **Requests:** a search result has a button to send a friend request. The other person must accept before the two are friends. Nobody becomes friends automatically.
- **Welcome:** a new member is offered San as a first friend, once, and can say no. Yes makes them friends straight away, because San has agreed in advance.
- **Blocking:** two people with a block in either direction can't find each other or send requests.

There are no extra privacy settings: every member can be found by every other member who isn't blocked. San can see member names in the Supabase dashboard.
