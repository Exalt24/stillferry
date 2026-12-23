# Review round 3 of 2.0 with three reviewers (2026-12-24, reviewed at bc17070)

FINDINGS: the number in brackets is likelihood times impact.

## Failures and data safety

F1. [6] A removal waiting for an answer can be carried out without it. `lib/core/keep_engine.dart:756-770` and `removalAsks` at 277: each sync decides again. 30 photos, 18 deleted on the server and held; 7 new ones added before the answer; after two syncs 18 of 37 no longer asks, `held` empties and the 18 files are deleted. Same when some are restored: 25 of 100 held, 5 restored, 20 deleted at once. The partial-list branch (763-766) also empties `held`.
F2. [4] Changing the key or address re-uploads photos deleted on the server: `saveServer` calls `forgetServer()` on any URL or key change and drops the `done` rows. `lib/data/settings.dart:31-33`, `lib/data/app_db.dart:119-123`, `lib/app_controller.dart:559, 574-576`.
F3. [4] "Stop keeping" during a download can still put the file on the phone: the failed hash writes the deleted row back as `retry`. `lib/core/keep_engine.dart:875-946`, `lib/background/keep_run.dart:81, 106-116`.
F4. [2] Turning backup off does not stop a background upload already running. `lib/background/upload_job.dart:25-40, 159`, `lib/app_controller.dart:261-266`.
F5. [2] Same as screens item 6 ("Download again" restores every album).
F6. [2] In the background, one large video can block older photos on a server without resumable upload. `lib/core/upload_engine.dart:416, 493-544`.

## Accessibility and settings

A1. [4] A zoomed photo cannot be panned sideways: the `PageView` takes the drag first. `lib/ui/viewer_page.dart:140, 213`.
A2. [4] Without `user.read`, a new key or address for the same account turns backup off. `lib/app_controller.dart:524-530, 567-568`, `lib/ui/connect_page.dart:167`.
A3. [4] The People list in Rules loads once and Refresh does not reload it. `lib/ui/albums_page.dart:299-316, 382`.
A4. [3] Same as F4 (backup off does not stop a running background upload).
A5. [2] "Hide details" on the Help page does nothing. `lib/ui/help_page.dart:45`.
A6. [2] An album page shows "Adds 0 B" after you stop keeping it. `lib/ui/album_page.dart:137-145, 191`.
A7. [2] The timeline scrubber is an unlabeled, inert node for screen readers. `lib/ui/scrubber.dart:106-114`.
A8. [2] Day headers are not headings and the count has no unit. `lib/ui/timeline_view.dart:130-137`.
A9. [2] Declining photo access from Settings can open the system settings at once. `lib/ui/settings_page.dart:85-87`, `StillferryMediaPlugin.kt:259-260`.
A10. [2] Same as screens item 1 (selected photos reads "On").
A11. [2] "Back up now" on mobile data with "Wi-Fi only" on gives no lasting feedback on Android 10 to 13. `lib/app_controller.dart:635-651`, `lib/core/backup_status.dart:147-155`.
A12. [1] Changing "Wi-Fi only" after turning backup off can start a pointless run. `lib/app_controller.dart:271-276, 673-676`.

## Screens and copy

1. [4] Android 14 "Select photos" access reads as "On" under "Skip photos already on this phone" and the tile can no longer be tapped, so unpicked photos are downloaded again. `lib/ui/settings_page.dart:76-79, 227-230`.
2. [4] Rules such as "Last month" and "Favourites" delete the phone copy when a photo stops matching, which `docs/privacy.html:27`, `lib/ui/help_page.dart:41` and `README.md:19` do not say.
3. [4] A date rule's removal question warns the phone may be the only place left when photos have only aged out. `lib/ui/kept_page.dart:186-187`.
4. [3] `docs/privacy.html:22` says background downloads and backup show a notification with a stop button; the 15 minute job shows neither. `lib/background/upload_job.dart:128-179`.
5. [2] "New photos only" also uploads new videos and the choice does not say so. `lib/ui/backup_page.dart:240-245`.
6. [2] "Download again" on one card restores deleted files in every kept album. `lib/ui/kept_page.dart:280-292`, `lib/core/keep_engine.dart:700-718`.
7. [2] `docs/privacy.html:15` says attach files are removed later; cleanup only runs on the next attach download. `ImmichDocumentsProvider.kt:356-365`.
8. [2] "Check now" gives no sign that it ran. `lib/ui/kept_page.dart:86-91`, `lib/keep_controller.dart:501-505`.
9. [2] A failed download run can say "Backup stopped" with backup off. `lib/background/backlog.dart:28-31`.
10. [2] `README.md:137` names a test folder that does not exist; the test is under `android/app/src/androidTest/`.
11. [1] The viewer blames an unreachable server for any preview failure. `lib/ui/viewer_page.dart:222-227`.
12. [1] `README.md:90` says the core has no I/O imports; `lib/core/sha1.dart` imports `dart:io`.
