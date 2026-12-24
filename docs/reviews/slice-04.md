# Slice 04 review request: friends, report and block

Branch `slice/04-friends`, built on 24 Dec 2026 from the finished slice 03 branch. Its pull request goes into the slice 03 branch.

## Questions for San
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

## Check results · 24 Dec 2026
RESULTS

## Rules touched
2 (RLS on every new table; signed-out people, non-friends and blocked members read nothing they shouldn't), 7 (reports have fixed reasons and no free text), 8 (new migration only), 10 (search built here; nobody becomes friends automatically), 11 (no "add me" link, no extra privacy settings), 12 and 13 (tested on a database with members and trays).

## New libraries (rule 9)
None.

## Tests added
| Test | Covers |
|---|---|
| `25_friends` (146) | Access, search, requests, blocks, reports, the welcome offer, limits and account deletion |
| `26_friends_races` (27) | Two people at the same moment: both asking, accept against block, cancel against accept, both blocking, and each against deleting an account |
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
- If two people who have blocked or reported each other delete their accounts in the same instant, one deletion may need a second try. The app already asks for one, and the cleanup job finishes it.
