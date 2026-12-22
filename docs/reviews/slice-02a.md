# Slice 02a review request: private log

Branch `taesan518-del/slice/02a-private-log`. Built overnight on 23 Dec 2026 without San.

## Questions for San
Each has a working choice in place that is easy to undo.

1. **Photos disappear after 24 hours for now. Is that all right until the privacy check exists?** The privacy rules say a photo without a passed check gets no link and is deleted 24 hours after saving, "whether or not a worker ran". The check isn't built, so this applies to every photo. The log entry, its date and all totals stay, and the entry says "This photo couldn't be checked, so it was deleted. Your log entry is kept." I kept the rule because you asked me to leave out anything that conflicts with it. To keep test photos longer, change one interval in `finish_tray`, in a new migration.
2. **Deleted photos rely on somebody using the app.** Deleting a tray or account removes its photos straight away. If that fails, or a photo passes its 24 hours, it is removed the next time any member opens a photo, saves or deletes. Until then nobody can see it. A scheduled job needs a secret on the hosted project, which I wasn't to touch. It is needed before launch.
3. **The `log` analytics event isn't queued yet.** docs/analytics-events.md expects it from `save-tray`. You didn't list it for this slice, and nothing is sent anywhere yet. It must be added before 18 January, because week-4 retention is counted from it.
4. **Weeks run Monday to Sunday.** Deleting the only tray in a week takes that week off "total weeks logged".
5. **"Recent categories first" means the last three you used,** then the rest in your order.
6. **Category totals follow the year of the month on screen,** by the tray's date. Categories with no trays that year aren't listed.
7. **You can't change a tray's category or date after saving.** Delete it and log it again. data-model.md allows a category change later.
8. **I changed the docs to match:** your ten categories replace the six in data-model.md, and the photo now goes through our server function rather than straight to storage, so nothing unchecked is ever stored.

## What changed
- **First fixes** (`Forget the email hash…`): a send that Auth reports as failed now clears both places the hashed email was kept, including when the address turned out to be verified already. The Maestro typo flow erases until nothing of the typo is left. The invite-switching bug is untouched, as San asked. docs/spec.md has the sharing limits.
- **Database** (`20261223000200_trays.sql`): `trays`, the private `tray-photos` bucket, `my_log` for the totals, and service-only operations for saving, deleting and purging.
- **Edge Functions:** `save-tray`, `delete-tray` and `photo-urls`. `delete-account` now removes photos first.
- **App:** the Log tab (totals, month calendar, categories), Log a tray, a day's trays, and one tray with Delete. Styles are in `src/theme`.
- **Photo library picker:** development builds, and builds made with `EXPO_PUBLIC_TEST_PHOTO_LIBRARY=on`. It is compiled out of any other build.

## Rules touched
1 (keys), 2 (RLS), 3 (private bucket, 60-second links), 4 (owner only; 24-hour cutoff), 5 (resize and strip in the app, checked again on the server), 6 (San's exception for 02a), 7 (no text fields), 8 (new migrations only), 9 (libraries below).

## New libraries (rule 9)
| Library | Reason |
|---|---|
| expo-image-picker | The stand-in photo picker San approved. Only used in development and test builds |
| expo-image-manipulator | Crops and resizes to 1080 px and re-encodes as JPEG |
| expo-file-system | Deletes the temporary copies that the two libraries above leave on the phone |
| expo-image | Shows photos from memory only. React Native's own image view can cache them to disk |

## How to test by tapping
1. Log tab: Total trays 0, Total weeks logged 0.
2. Log a tray > Choose a photo > pick one > pick a category > Save.
3. Today's square shows the photo. Both totals are 1, and the category is listed.
4. Tap today, then the tray. Delete tray > Delete. Both totals are 0 again.
5. Log two trays on one day: a small 2 appears. Change the date of another to last month and look for it there.

## Unsure
- Stripping every metadata block also removes the colour profile, so colours may look slightly flatter on some photos.
- The photo is drawn again from a renewed link about every 45 seconds. The picture itself stays in memory, so it isn't downloaded again.
