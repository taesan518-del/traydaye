# Privacy rules

## Guesses to confirm with San
1. The privacy check runs only on trays marked to share. Private logs are never sent to Gemini.
2. The check times out after 15 seconds. The owner can retry an `error` or `timeout` result up to 3 times. An `unsafe` result cannot be retried, and the fix is to retake the photo.
3. The check also blocks patient documents (lab slips, charts, labels, appointment lists), not just the four named in the spec.
4. Brand names printed on instruments and materials are allowed. Any other readable text that could name a person is blocked.
5. San never opens private photos. The service role is used on photos only inside `privacy-check` and the deletion functions.
6. Supabase backups keep deleted data for up to 7 days, then it is gone.
7. Account deletion also deletes the person in PostHog.

## Who sees what
| item | owner | friend | non-friend or blocked | signed out |
|---|---|---|---|---|
| Private log tray and photo | yes | no | no | no |
| Shared tray, `checking`, `blocked` or `check_failed` | yes | no | no | no |
| Shared tray, `shared` | yes | yes | no | no |
| Procedure counts | yes | no | no | no |
| Privacy check result and reasons | yes | no | no | no |
| Profile (name, avatar) | yes | yes | name and avatar only by friend code, nothing if blocked | no |
| Who Bit a tray | tray owner | own Bite only, plus the count | no | no |
| Waves | sender and recipient | n/a | no | no |
| Achievements | self | no | no | no |
| Reports | reporter | no | no | no |

A block in either direction acts as "not friends". It also hides the blocked person's existing Bites, waves and profile from the blocker, and the other way round.

## The privacy check
1. On the device: camera only (no gallery). The photo is resized to 1080 x 1080 JPEG, and EXIF, GPS and all other metadata are stripped before upload.
2. The upload goes to the private bucket. The tray row is created with status `checking`.
3. The Edge Function `privacy-check` reads the photo using the service role and sends it to Gemini (paid tier, not used for training) with a fixed prompt.
4. The function blocks the photo if it shows any of these:
   - `face`: any face or part of a face, including in reflections or photos
   - `screen`: any monitor, phone, tablet or other display that is switched on
   - `name`: any readable personal name or handwriting that could identify a person
   - `xray`: radiographs, scans or intraoral images
   - `patient_document`: lab slips, charts, labels, appointment books, referral letters
5. Result:
   - `safe`: status becomes `shared` and friends can see the tray.
   - `unsafe`: status becomes `blocked`, the tray stays in the private log, and the owner is told which reason applied.
   - `error` or `timeout`, or the model returns anything other than a clear safe answer: status becomes `check_failed` and the tray stays private (rule 4).
6. Only the result, the reasons, the model id and the duration are stored. The image is never logged, and it is never sent anywhere except Gemini.
7. Nothing about the photo goes to PostHog or Sentry.

## Data stored outside Australia
- Analytics go to PostHog's EU cloud (decided by San). The pilot privacy notice must disclose this, and say what is sent: the Supabase user id and the events in analytics-events.md, with no names, emails or photos.

## Reporting
- Any tray or profile a user can see can be reported. The reason is picked from a fixed list (`patient_info`, `inappropriate`, `harassment`, `other`), with no free-text field.
- A reported tray is hidden from the reporter straight away.
- San reviews reports in the dashboard within 24 hours during the pilot. Possible actions are deleting the tray or removing the user.

## Deletion
- **Tray:** the owner deletes it in the app. The row, its photo, Bites, privacy checks and hall markers are removed straight away. Signed URLs that were already issued stop working within 10 minutes. The widget drops the tray on its next refresh.
- **Account:** in the app, the Edge Function `delete-account` removes the user's storage folder, then the auth user. Every row cascades. Reports the user filed are deleted. Reports about the user keep the reason only, with the tray link set to null. The function also deletes the PostHog person. The account cannot be recovered after that.
- **Block:** removes the friendship. Unblocking does not restore it, so a new friend request is needed.
