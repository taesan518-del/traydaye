# Before launch

San, 24 Dec 2026: no real member is invited until everything here is done. Each reviewer finding that was too rare to stop for is listed with how it could happen and the fix.

## To fix
| # | From | What could happen | How | Fix |
|---|---|---|---|---|
| 1 | 02b, review 3, finding 4 | Photo checks and clean-up run late for a moment. No photo is shown for longer, because links have their own cutoff. | The scheduled job that retries checks reaches a tray that is locked by something else, such as a save, and waits for it before going on to other members' trays. | Skip a locked tray and pick it up a minute later (`skip locked`), then read the deadline again. Handle expired photos in a transaction of their own. |

## To test or set up
| # | What | Who |
|---|---|---|
| 1 | Test the privacy check on 150 to 200 sample photos by 31 December 2026, with no risky photo missed. Include faces, names on paper and X-ray films with no screen in view. | San and Claude Code |
| 2 | Read https://ai.google.dev/gemini-api/terms | San |
| 3 | On the hosted project: set `GEMINI_API_KEY` as an Edge Function secret. | San |
| 4 | On the hosted project: check that a late photo upload is refused (slice 02a, question 2). | Claude Code, once San sets the project up |
| 5 | On the hosted project: check that the gateway tests login tokens for `delete-account` (slice 01, Unsure 14). | Claude Code, once San sets the project up |

The features due before launch are in docs/spec.md.
