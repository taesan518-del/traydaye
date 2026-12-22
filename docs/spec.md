# TrayDaye pilot spec

Pilot: 18 Jan to 15 Feb 2027, up to 100 members, aimed at recently graduated dentists. Anyone with the TestFlight link can join; the app doesn't check who is a dentist.
Question it answers: will new graduates keep logging and sharing tray set-ups without being chased?

## In the pilot build
- Open sign-up with an emailed code and no invite code (a later slice; see "Open sign-up")
- An "add me" link for making friends, and San offered as a first friend
- Simple avatar with a few starting outfits, plus the founding sunglasses for every pilot member
- Camera with the reminder "Set-ups only, before the patient comes in"
- Two buttons: Log (private) and Log & share
- Privacy AI check on every photo (faces, screens, names, X-rays); nothing is shared until it passes, and failing photos are deleted
- Private log with simple counts by procedure category
- Friends feed with the Bite reaction (outline molar that becomes a bitten, filled tooth)
- Static hall: friends' avatars hold their latest shared tray, a "new" marker, real waves only
- Hidden achievements awarded by San by hand, each unlocking one outfit item
- Report, delete, block, and account deletion in the app. All must work before launch
- Analytics events: sign-up, log, share, hall visit, wave, invite, Bite
- Sounds and haptics on posting, the Bite tap and hall interactions
- iPhone home-screen widget of friends' latest trays, built last and dropped if unfinished by 11 January

## Not in the pilot
User search, automatic friendships, Explore, cosmetic shop, profile themes, gallery uploads, long captions, AI instrument identification, advanced stats and recaps, comments, catch-up mode, live hall movement, randomised gestures, automatic achievement engine, full moderation tools, dashboards, in-app purchases.

## Open sign-up
San's decision, 23 Dec 2026. It replaces invite-only sign-up.

**When:** its own slice, after the privacy check and before launch on 18 January 2027. **Until it is merged, the current code still uses single-use invites**, and the invite sections of data-model.md describe what is running.

**Joining**
1. The person installs the app from the TestFlight link and enters their email.
2. They enter the 6-digit code we email them.
3. They type their own first name, 1 to 30 letters. The app shows it back and asks them to confirm, because it can't be changed in the app. San can fix a mistake by hand.

There is no invite code. A returning member uses the same first two steps and goes straight to the hall.

**How many people:** TestFlight's tester cap limits installs. The server also stops at 100 members, because one tester can make several accounts and the server can be reached without the app. When it is full, existing members can still sign in, and everyone sees the same message: "The pilot is full. If you're already a member, we've sent you a code."

**Friends**
- Each member has an "add me" link to share. There is still no user search.
- Opening the link shows the owner's name and avatar and a "Send request" button. The link's owner must accept before the two are friends.
- Nobody becomes friends automatically.

**Welcome:** after joining, a new member is offered San as a first friend, once.
- Yes makes them friends straight away, because San has agreed in advance. San and the member then see each other's shared trays, and the offer says so.
- No is a normal choice. Nothing is sent to San, and the member can still use San's "add me" link later.

### What open sign-up needs to stay safe
An invite code used to prove that San knew the person. These replace it. All must be done before open sign-up is switched on. Numbers marked * are proposals to settle in that slice.

Accounts and code emails:
- [ ] **Only our server creates accounts.** Supabase Auth's own public sign-up stays off, so nobody can skip the limits below.
- [ ] **Limits on code emails**, for new and returning members alike: one a minute per address, 5 an hour per address*, 30 an hour per network address*, and a daily total for the whole app*. The network limit must allow a group joining on one Wi-Fi.
- [ ] **Limits on guessing the emailed code**, and codes that expire within an hour.
- [ ] **The 100-member limit**, checked when an account joins so that two people can't both take the last place.
- [ ] **A check against scripts**, such as Apple's App Attest or a CAPTCHA. Choose one in that slice.
- [ ] **A sign-up off switch** San can use without an app update. It doesn't affect existing members.
- [ ] **Cleanup** of accounts that never finish joining, as now.
- [ ] **The same answer for every address**, so the email screen doesn't reveal who has an account. Today Supabase Auth gives this away if someone calls it directly for a returning sign-in, so the slice must close that or ask San to accept it.

People and content:
- [ ] **Report, block and account deletion work and are tested**, including on someone who has only sent a friend request.
- [ ] **Limits on friend requests:** link lookups, requests sent per day* and requests waiting*. Declining is silent.
- [ ] **A way to replace an "add me" link** that has spread too far. The old link stops working at once.
- [ ] **A limit on photos per member per day***, because each one costs a paid privacy check.
- [ ] **San can remove an account** and correct or remove an unsuitable name, within 24 hours of a report.
- [ ] **The pilot privacy notice shown before joining.** Members no longer hear from San first.

Before the TestFlight link goes out:
- [ ] The hosted checks in docs/reviews/slice-01.md (Unsure 8) pass, and the email service can handle a group joining at once.
- [ ] Apple has reviewed the first external build, and the link's tester limit is set.

Known limits: one person can still join twice with two email addresses, and someone San removes can come back with a new one. Keeping a list of removed people would conflict with the account-deletion promise, so it needs San's decision first.
