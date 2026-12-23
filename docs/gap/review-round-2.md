# Review round 2 of 2.0 with three reviewers (2026-12-23, reviewed at eb7665f)

FINDINGS: 31 distinct. The number in brackets is likelihood times impact.

## Losing or exposing photos

1. [6] A photo moved or renamed before it uploads is never backed up. `lib/core/upload_engine.dart:296-338`: the queued row keeps the old path, enqueue skips the same checksum, and the row ends failed for good. Same when one of two identical files holds the row and is deleted.
2. [6] The "N items left this album" card deletes with one tap, no confirmation, although items land there after being deleted on the server, so the phone copies may be the only ones. `lib/ui/kept_page.dart:221-236`.
3. [6] "Back up this phone" stays on after sign out or a server change, so `connect` uploads to the next account with no "What to back up" prompt. `lib/data/settings.dart:57-71`, `lib/app_controller.dart:476-478, 603-613`. Related: a key made from the first screen's instructions lacks `asset.upload` in that case.
4. [3] "Remove older files?" says the files stay on the server without checking; gone and held items are included. `lib/ui/settings_page.dart:119`, `lib/core/keep_engine.dart:377-386, 481-490`.

## Notifications and messages that are wrong

5. [6] Deleting a queued photo leaves a failed row for good and every later run warns that a file is not on the server, with nothing in the app to show why. `lib/core/upload_engine.dart`, `lib/background/backlog_run.dart:113-121`.
6. [6] "Albums up to date" is posted when the server was unreachable, when another job held the lock (runKeep returned null), or when files failed in an earlier run. `lib/background/backlog.dart:92, 124-133`, `lib/core/keep_engine.dart:668-677`.
7. [4] Unplugging with "Only while charging" on says "Downloads paused. Open Stillferry to carry on." `lib/background/backlog.dart:99-123`.
8. [4] Leaving Wi-Fi says "Uploads are paused in Stillferry". `lib/background/backlog_run.dart:100-104`, `lib/background/upload_job.dart:27-34`.
9. [3] Reopening the app starts a run that posts a notification when nothing can or needs to happen. `lib/keep_controller.dart:238-245`, `lib/background/backlog.dart:99-133`.
10. [4] "N items left this album on your server" is shown for Favourites, Last N months and person rules, where the photos are still on the server. `lib/ui/kept_page.dart:224`.
11. [2] "No longer on your server" for an album that was only unshared. `lib/ui/kept_page.dart:214`, `lib/keep_controller.dart:274`.
12. [2] The file picker says the server is not reachable when the key was refused. `ImmichDocumentsProvider.kt:311-322`.

## Buttons and switches that do not do what they say

13. [4] Stop (notification and status card) does not stop backup: `PauseGate` ignores `stopPressed`, the periodic job and app resume carry on. `lib/background/upload_job.dart:26-35`, `lib/keep_controller.dart:240-245, 404-408`.
14. [4] "Pause uploads" and the backup card's Stop also stall album downloads. `lib/app_controller.dart:557-560, 594-598` (compare `:256-259`).
15. [4] "Check now" and "Download again" silently switch off "Pause downloads". `lib/keep_controller.dart:449-460`, `lib/ui/kept_page.dart:88-93`.
16. [2] Saving a new key or address cancels "Pause uploads". `lib/app_controller.dart:478, 540`.
17. [2] Changing only the API key leaves the Albums tab and its error banner stale. `lib/ui/app.dart:72-73`.
18. [2] Turning "Wi-Fi only" off does not start waiting downloads on Android 10 to 13. `lib/app_controller.dart:568-572`.
19. [2] The file picker downloads originals over mobile data with "Wi-Fi only" on. `ImmichDocumentsProvider.kt:338-385`.
20. [2] Keeping an album again after sign out can be refused for space although its files are already on the phone. `lib/core/keep_engine.dart:323-328`, `lib/data/keep_io.dart:158-165`.
21. [2] Turning backup off and on defaults to "New photos only" even when it was "Everything". `lib/ui/backup_page.dart:20-26, 190`.

## Text and accessibility

22. [4] The sign-out dialog does not say the kept albums and rules are forgotten. `lib/ui/settings_page.dart:80-82`.
23. [3] `docs/privacy.html:17` says thumbnails are drawn from the phone and held in memory; unkept albums use server thumbnails and the file picker caches thumbnails on disk.
24. [2] `docs/privacy.html:27` says large removals ask first; only changing the limit asks, a sync evicts silently.
25. [2] On Android 10 the Free Up Space advice names only the Pictures folder; videos are under Movies. `lib/ui/kept_page.dart:183`.
26. [2] Storage limit options are under 48 dp. `lib/ui/cap_dialog.dart:52-65`.
27. [2] At font scale 2.0 notices are squeezed beside their buttons. `lib/ui/kept_page.dart:59-69`, `lib/ui/album_page.dart:236-244`.
28. [2] Confirmation dialogs that warn about data do not scroll. `lib/ui/album_page.dart:65-71`, `lib/ui/settings_page.dart:116-120`.
29. [2] Live regions re-announce every progress step to TalkBack. `lib/ui/backup_page.dart:410-412`, `lib/ui/kept_page.dart:60-62`.
30. [2] The timeline scrubber takes vertical drags along the whole right edge. `lib/ui/timeline_view.dart:97-103`, `lib/ui/scrubber.dart:59-66`.

## Pictures

31. [4] `docs/play/screenshots/4-airplane-mode.png` shows tabs the app now hides offline, and both `docs/screenshots/2.0/02-albums-*.png` show an album page behind a permission prompt instead of the Albums screen.
