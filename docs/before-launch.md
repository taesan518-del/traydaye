# Before launch

San, 24 Dec 2026: no real member is invited until everything here is done. Each reviewer finding that was too rare to stop for is listed with how it could happen and the fix.

## To fix
| # | From | What could happen | How | Fix |
|---|---|---|---|---|
| 1 | 02b, review 3, finding 4 | Photo checks and clean-up run late for a moment. No photo is shown for longer, because links have their own cutoff. | The scheduled job that retries checks reaches a tray that is locked by something else, such as a save, and waits for it before going on to other members' trays. | Skip a locked tray and pick it up a minute later (`skip locked`), then read the deadline again. Handle expired photos in a transaction of their own. |
| 2 | 04, San | Nobody tells San when a member reports someone. | Reports wait in the dashboard until San looks. | Once the email provider is set up, email San when a report arrives. San asked for this on 25 Dec 2026. |
| 3 | 04, review 4, finding 3 | An email that never went still counts, for an hour, towards the address's 6. | Auth takes over a minute to say that a send failed, and the person has asked again meanwhile. | Keep each attempt until its answer is in, not only the latest for an address. |
| 4 | 04, review 6, finding 2 | Somebody on one network asks for up to 900 emails in an hour, to addresses that aren't theirs. | 150 addresses, 6 times each, on purpose. The hosted hourly limit stops it at 1,000 for everybody. | Watch how many emails go out in the first weeks. If it happens, add a separate limit for each network on emails sent. |
| 5 | 04, review 7, finding 1 | A returning member is told to wait a minute when they should wait longer. | The whole project has sent its hourly emails. Auth gives the same answer for that as for asking twice in a minute. | Word the message so that it fits both. |

## To test or set up
| # | What | Who |
|---|---|---|
| 1 | Test the privacy check on 150 to 200 sample photos by 31 December 2026, with no risky photo missed. Include faces, names on paper and X-ray films with no screen in view. | San and Claude Code |
| 2 | Read https://ai.google.dev/gemini-api/terms | San |
| 3 | On the hosted project: set `GEMINI_API_KEY` as an Edge Function secret. | San |
| 4 | On the hosted project: check that a late photo upload is refused (slice 02a, question 2). | Claude Code, once San sets the project up |
| 5 | On the hosted project: set up an email provider for the sign-in codes, with the 6-digit template and at least 60 seconds between codes for one address. The built-in one sends only 2 an hour. Raise Auth's hourly email limit to at least 1,000, and choose a provider plan that allows as many an hour: a class of 100 whose emails are slow can ask for 600. Then check both numbers in their dashboards, and ask for codes for 100 variations (name+1@, name+2@…) of an address we own, six rounds a minute apart. | San and Claude Code |
| 6 | On the hosted project: check that the gateway tests login tokens for `delete-account` (slice 01, Unsure 14). | Claude Code, once San sets the project up |
| 7 | On the hosted project, once San has joined with their own account: run `select private.set_welcome_friend('sans_username');` in the SQL editor. Until then nobody is offered San as a first friend. | San |
| 8 | Read member reports within 24 hours: `select * from private.reports_to_read;` in the SQL editor. Nothing tells San when one arrives until To fix 2 is done. | San |
| 9 | On the hosted project: check that `join` counts each network by its real address. Ask for codes from two networks, and once with forged `cf-connecting-ip`, `x-real-ip` and `x-forwarded-for` headers, then look at `private.code_limits`. If everyone shared one count, 150 addresses an hour would be the limit for the whole pilot. | Claude Code, once San sets the project up |
| 10 | On the hosted project, once San has joined: run `select private.claim_username('their_username', 'san');` in the SQL editor. | San |

## Decided
- **An email address shows whether it has an account.** Fine for the pilot (San, 25 Dec 2026), now that a network can ask about only 150 addresses an hour. Supabase Auth's own endpoint answers the same way, with its own limit of 30 requests in 5 minutes for each network.
- **A class entering codes at once.** Supabase Auth checks 30 codes in 5 minutes for each network, and sends members' codes at the same rate. If 100 people do it at the same moment, the last wait about 12 minutes, and the app tells them to wait. The limit can be raised on the hosted project, but it also protects accounts from somebody guessing codes, so it stays as it is unless San decides otherwise.
- **Code emails** are limited for each address and network (`20261225001100`).

The features due before launch are in docs/spec.md.
