# Pilot analytics

## Open guesses
1. `bite` identifies the tray by its `log_id` correlation ID, not the database `tray_id`, so no database keys go to PostHog.
2. `hall_visit` and `invite` are reported by the app to the authenticated `track` Edge Function. All seven events go through the server outbox (`analytics_delivery` in data-model.md).

## Collection boundary

PostHog's EU cloud receives only the seven events below. San approved `bite` in addition to the original six, and docs/spec.md lists all seven.

What PostHog must not do:
- Turn off autocapture, automatic screen and lifecycle events, session replay, surveys, person enrichment, IP capture and location enrichment.

What we must never send:
- Emails, display names, photos, URLs, paths, tray IDs, procedure categories, model reasons, prompts, durations, recipient IDs, contact details, codes, "add me" links, clipboard data or free text.
- Request bodies or headers.

How sending works:
- **Server events:** a server emitter sends them from the outbox.
- **App events:** the app posts `hall_visit` and `invite` to `track`. It takes the actor from the session, rejects frozen or deleted accounts, and queues an outbox row. The app never calls PostHog directly. Unlisted fields and invalid values are rejected on every path.
- **Local queue:** the app may hold unsent app events while offline, but clears them on sign-out and deletion. A replay after deletion is rejected by `track`.
- **Account deletion:** pending sends are cancelled, and the person and their events are removed from PostHog. It is the only thing that removes events.
- **Tray deletion:** events are unchanged, whether delivered or not (see data-model.md, analytics_delivery).

## Exact common fields

| Field | Type and source |
|---|---|
| distinct_id | UUID of the authenticated actor, or the live owner of the committed server action |
| timestamp | UTC ISO 8601 occurrence time; server time for server events and device time for app events; stable on retry |
| $insert_id | Random UUID per logical event, reused on delivery retries |
| app_version | String from an allowlist of shipped builds |
| platform | Enum `ios` or `android` |
| pilot_day | Integer 1 to 29: the Sydney calendar date of `timestamp`, minus 18 January 2027, plus one; 1 for a `sign_up` from before the pilot |

App version and platform:
- They are checked at joining, at save and on each server action.
- Every `share` result, including one that finishes in the background, uses the details from the original save.

Correlation ID:
- Each completed log gets its own random `log_id`, unrelated to database keys or object paths.
- Only the emitter and the check service can read which tray a `log_id` belongs to.
- Analytics identifiers are never exposed through friend reads.

No events are sent outside the pilot dates.

Sign-ups before the pilot (San, 22 Dec 2026): most members join during onboarding, before 18 January 2027.
- Their `sign_up` is queued as usual and stays in the outbox, unsent.
- It is sent when the pilot window opens, and it is not dropped.
- It keeps its real sign-up time as `timestamp`, and its `pilot_day` is 1 (San confirmed, 22 Dec 2026).
- Those members count as eligible from week 1.
- Open sign-up (docs/spec.md) stays open during the pilot, so some members join later. They count as eligible from the week they join.
- Account deletion before the window opens cancels it like any pending event.

## Events

The extra fields below are the complete list for each event. Each committed event gets one stable delivery ID. Deduplicate by `$insert_id` before aggregating, so retried deliveries don't count as new actions.

| Event | Trigger and source | Additional fields |
|---|---|---|
| sign_up | The join service (invite redemption in the current code, open sign-up later), after the account and starter grants are finalized; once per account | None |
| log | Save service, once, after the upload and the `saved_at` commit; either button | `log_id` UUID, `intent` enum `private` or `share` |
| share | privacy-check, after each committed attempt on a share-intent tray, including background retries and deadline recovery | `log_id` UUID, `attempt` integer 1 to 9, `result` enum `safe`, `unsafe`, `error` or `timeout` |
| hall_visit | App via `track`, each time the hall is opened in the foreground | `friends_shown` nonnegative integer, `new_count` integer from zero to `friends_shown` |
| wave | Server, on a committed wave from the sender | `is_wave_back` boolean, true if a wave in the other direction happened in the previous 24 hours, within the current friendship |
| bite | Server, when a Bite is committed or removed through `set_bite` | `log_id` UUID of the tray's log, `action` enum `added` or `removed` (`pilot_day` is a common field) |
| invite | App via `track`, when the "add me" link is copied or its share sheet closes; once per attempt | `method` enum `copy_link` or `share_sheet`, `outcome` enum `completed`, `cancelled`, `failed` or `unknown` |

Meaning of the fields:
- **sign_up:** open sign-up doesn't change what is sent. An email entered, a code sent or an unfinished join is not an event.
- **invite:** this means sharing an "add me" link. It has nothing to do with the single-use invite codes in the current code.
  - A successful copy counts as `completed`. For the share sheet, `completed` means a positive result, `cancelled` means the user cancelled, `failed` means the sheet reported an error, and `unknown` means the operating system can't tell.
  - `completed` measures the sharing action, not delivery or acceptance.
  - Single-use invite codes, friend requests, acceptances, link resets and the answer to the welcome offer are not tracked.
- **share:**
  - A `share` event records one check attempt, and only `safe` means the tray was published.
  - Checks on private logs aren't sent. Their results stay in the database.
  - A later quarantine still counts as a past publication, never as a new event.

## Pilot calculations

Confirmed by San.

Time windows:
- Use Australia/Sydney time and half-open weeks starting at midnight on 18 January, 25 January, 1 February and 8 February 2027.
- 15 February is follow-up only. Safe outcomes for earlier logs count through the end of that day.

Rules for every measure:
- Report missing deliveries and the effects of deletions alongside the results.
- Use the same retained cohort for the numerator and the denominator.
- A zero denominator gives no estimate.
- With open sign-up, nothing confirms that a member is a recently graduated dentist, and one person can have two accounts. Say so alongside the results. Accounts San removes are deleted from PostHog, so they drop out of every measure.

Measures:
- **Headline: week-4 retention.** The share of distinct actors with at least one `log` in week 1 who also have at least one `log` in week 4. The target is 50% or more.
- **Eligible members** are the distinct `sign_up` actors as of the end of that week.
- **Weekly logging rate** is the distinct eligible actors with at least one `log` that week, divided by eligible members.
- **Active members** are the distinct eligible actors with a `log`, `hall_visit`, `wave`, `bite` or `invite` that week.
  - This measures recorded participation.
  - It leaves out sign-up alone, background checks, and app opens with no tracked action.
- **Counting logs.** Logs are counted only from `log` events whose timestamp falls in the week, for eligible actors. `bite` and `share` events never count as logs, even though they carry a `log_id`.
- **Logs per active member** is the week's distinct `log_id` count on `log` events, divided by active members.
- **Share of logs shared** is the fraction of that week's logs (counted as above) with at least one `safe` share by the cutoff.
  - Join on `distinct_id` and `log_id` across weeks.
  - Private and failed logs are in the denominator. Each log counts at most once.
- **Waves per active member** is the week's deduplicated wave count divided by active members. Count sent waves only.
