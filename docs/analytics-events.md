# Pilot analytics

## Collection boundary

PostHog EU receives only the six spec events below. The earlier draft records San's approval of Bite tracking, but docs/spec.md lists six events. Keep Bite analytics disabled until the scope documents agree. The reaction itself remains in the pilot.

Use a validated Edge emitter for both app and server actions. Disable autocapture, automatic screen and lifecycle events, session replay, surveys, person enrichment, IP capture and location enrichment. Reject unlisted fields and invalid values before dispatch. Never attach emails, display names, photos, URLs, paths, tray IDs, procedure categories, model reasons, prompts, durations, recipient IDs, contact details, codes, clipboard data or free text. Do not forward request bodies or headers. Deletion suppresses pending sends and removes the person's events as well as their profile.

## Exact common fields

| Field | Type and source |
|---|---|
| distinct_id | UUID of the authenticated actor from Auth, or the live owner of the committed server action |
| timestamp | UTC ISO 8601 occurrence time from server, stable on retry |
| $insert_id | Random UUID per logical event, reused on delivery retries |
| app_version | String from an allowlist of shipped builds |
| platform | Enum ios or android |
| pilot_day | Integer 1–29, Sydney calendar date of timestamp minus 18 January 2027 plus one |

Validate version and platform at redemption, save and each app action. Use the original save context for all share results, including background completion. No event outside the pilot dates. Use an independent random UUID log_id per completed log, unrelated to database keys or object paths. Only the emitter and the check service can read the correlation mapping. Never expose analytics identifiers through friend reads.

## Events

Additional fields below are exhaustive. Each committed event gets one stable delivery ID. Deduplicate by $insert_id before aggregation. Do not count retries of event delivery as new actions.

| Event | Trigger and source | Additional fields |
|---|---|---|
| sign_up | Redemption service after successful account and grant finalization, once per account | None |
| log | Save service once after object upload and saved_at commit, either button | log_id UUID, intent enum private or share |
| share | privacy-check after each committed attempt, including deadline recovery | log_id UUID, attempt integer 1–4, result enum safe, unsafe, error or timeout |
| hall_visit | App on each foreground hall opening, once per opening | friends_shown nonnegative integer, new_count integer from zero through friends_shown |
| wave | Service on committed wave from the sender | is_wave_back boolean, true if a reverse wave occurred in the previous 24 hours |
| invite | App on friend-code copy or friend-link sheet closure, once per attempt | method enum copy_code or share_sheet, outcome enum completed, cancelled, failed or unknown |

A successful copy is completed. Use completed for a positive sheet result, cancelled for explicit cancellation, failed for a reported error and unknown when the OS cannot tell. Completion measures the sharing action, never delivery or acceptance. Exclude cohort codes and friend requests. A share event measures a check attempt. Only safe means publication. Count a later quarantine as a historical publication, never as a new event.

## Pilot calculations

Proposed for San's confirmation. Use Australia/Sydney time and half-open weeks starting at midnight on 18 January, 25 January, 1 February and 8 February 2027. Treat 15 February as follow-up only, including safe outcomes through the end of that day for earlier logs. Report missing delivery or deletion effects alongside results. Use the same retained cohort for numerator and denominator. A zero denominator gives no estimate.

- Eligible members are distinct sign_up actors by the end of that week. Weekly logging rate is distinct eligible actors with at least one log that week divided by eligible members.
- Active members are distinct eligible actors with a log, hall_visit, wave or invite that week. This measures recorded participation. It excludes sign-up alone, background checks and opens without a tracked action.
- Logs per active user is the week's distinct log_id count divided by active members.
- Share of logs shared is the fraction of that week's distinct logs with at least one safe share by the cutoff. Join on distinct_id and log_id across weeks. Include private and failed logs in the denominator and count each log at most once.
- Waves per active user is the week's deduplicated wave count divided by active members. Count sent waves only.
