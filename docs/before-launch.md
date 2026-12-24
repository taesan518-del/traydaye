# Before launch

San, 24 Dec 2026: no real member is invited until everything here is done. Each reviewer finding that was too rare to stop for is listed with how it could happen and the fix.

## To fix
| # | From | What could happen | How | Fix |
|---|---|---|---|---|
| 1 | 02b, review 3, finding 4 | Photo checks and clean-up run late for a moment. No photo is shown for longer, because links have their own cutoff. | The scheduled job that retries checks reaches a tray that is locked by something else, such as a save, and waits for it before going on to other members' trays. | Skip a locked tray and pick it up a minute later (`skip locked`), then read the deadline again. Handle expired photos in a transaction of their own. |
| 2 | 03, Claude Code | Someone makes the app send code emails to many addresses that aren't theirs, or uses up the hourly email allowance so that real people can't join. | Each address is limited to one code a minute, but one person can ask for many addresses. | Set Auth's hourly email limit on the hosted project, and turn on Supabase's captcha or add a limit per network address to `join`. |
| 3 | 03, review 1, finding 5 | Someone who types another person's email address learns whether it has a TrayDaye account. | The app, and Supabase Auth behind it, answers differently for a new address and a member's. | San decides whether this is fine for the pilot. If not, send every code from the server and always give the same answer. |

## To test or set up
| # | What | Who |
|---|---|---|
| 1 | Test the privacy check on 150 to 200 sample photos by 31 December 2026, with no risky photo missed. Include faces, names on paper and X-ray films with no screen in view. | San and Claude Code |
| 2 | Read https://ai.google.dev/gemini-api/terms | San |
| 3 | On the hosted project: set `GEMINI_API_KEY` as an Edge Function secret. | San |
| 4 | On the hosted project: check that a late photo upload is refused (slice 02a, question 2). | Claude Code, once San sets the project up |
| 5 | On the hosted project: set up an email provider for the sign-in codes, with the 6-digit template and at least 60 seconds between codes for one address. The built-in one sends only a few an hour. | San and Claude Code |
| 6 | On the hosted project: check that the gateway tests login tokens for `delete-account` (slice 01, Unsure 14). | Claude Code, once San sets the project up |
| 7 | On the hosted project, once San has joined with their own account: run `select private.set_welcome_friend('sans_username');` in the SQL editor. Until then nobody is offered San as a first friend. | San |
| 8 | Read member reports within 24 hours: `select * from private.reports_to_read;` in the SQL editor. Nothing tells San when one arrives. | San |

The features due before launch are in docs/spec.md.
