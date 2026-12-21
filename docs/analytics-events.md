# Analytics events

## Guesses to confirm with San
1. `share` is sent from the Edge Function `privacy-check` when the result is in, not from the app, so it is counted even if the app is closed.
2. `invite` means a member sharing their friend link or code. San's cohort invites are not tracked.
3. Friend requests are not tracked.
4. PostHog autocapture, session replay and surveys are off.

## Decided by San
- PostHog runs on its EU cloud (no Australian region exists). The pilot privacy notice must disclose this (see privacy-rules.md).
- `bite` is tracked in addition to the spec's six events.

## Rules
- Only the events below are sent (AGENTS.md).
- `distinct_id` is the Supabase user id. Emails, display names, photos, photo paths and free text are never sent.
- Every event carries: `app_version` (string), `platform` (`ios` or `android`), `pilot_day` (int, 1 to 29, counted from 18 Jan 2027 in Sydney time).

## Events
| event | sent from | when | fields |
|---|---|---|---|
| `sign_up` | app | the account is created and the first screen loads | none beyond the common fields |
| `log` | app | a tray row is saved, from either button | `tray_id` (uuid), `procedure_category` (enum), `intent` (`private` or `share`), `log_count` (int, the user's total after this one) |
| `share` | Edge Function | the privacy check finishes | `tray_id` (uuid), `procedure_category` (enum), `result` (`safe`, `unsafe`, `error` or `timeout`), `reasons` (string[]), `duration_ms` (int), `attempt` (int, 1 to 3) |
| `hall_visit` | app | the hall screen is opened | `friends_shown` (int), `new_count` (int, trays with the "new" marker) |
| `wave` | app | a wave is saved | `recipient_id` (uuid), `is_wave_back` (bool, true if the recipient waved at the sender in the last 24 hours) |
| `bite` | app | a Bite is added or removed | `tray_id` (uuid), `pilot_day` (int), `action` (`added` or `removed`) |
| `invite` | app | the share sheet for the friend link closes, or the code is copied | `method` (`share_sheet` or `copy_code`), `completed` (bool, from the share sheet result; always true for `copy_code`) |
