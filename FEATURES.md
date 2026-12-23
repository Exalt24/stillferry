# Feature standard

FEATURE intake | NA | the app reads the server's albums and the phone's media library; the only typed input is a server address and a key
FEATURE intake_shapes | NA | nothing is handed to the app; it takes whatever the albums and MediaStore list
FEATURE intake_feedback | USED | lib/ui/connect_page.dart, lib/ui/kept_page.dart | connect errors beside the button as a live region, one notice line saying what holds downloads up | tested: test/ui/kept_test.dart
FEATURE undo | USED | lib/ui/album_page.dart, lib/ui/kept_page.dart, lib/core/keep_engine.dart | stop keeping asks first with the space it frees; a large removal waits and offers Keep the files; sign out asks first and deletes no file | tested: test/core/keep_engine_test.dart
FEATURE empty_state | USED | lib/ui/albums_page.dart, lib/ui/kept_page.dart, lib/ui/album_page.dart, lib/ui/not_backed_up_page.dart | no albums yet, nothing kept yet, an album or rule with nothing in it, everything is on your server | tested: test/ui/kept_test.dart
FEATURE loading_state | USED | lib/ui/albums_page.dart, lib/ui/album_page.dart, lib/ui/backup_page.dart | progress bar while albums load and downloads wait, spinner on one album | tested: test/ui/status_card_test.dart
FEATURE error_state | USED | lib/keep_controller.dart, lib/ui/kept_page.dart, lib/core/backup_status.dart | one plain sentence per failure with the action that fixes it, a missing key permission named | tested: test/ui/kept_test.dart
FEATURE progress_cancel | USED | lib/background/backlog.dart, lib/ui/kept_page.dart | done of total and the file name in the notification, Stop on it and Resume in the app | tested: test/ui/kept_test.dart
FEATURE wait_feedback | USED | lib/app_controller.dart, lib/ui/kept_page.dart, lib/core/backup_status.dart | waiting for the network or the charger, items left to download, reading your photos | tested: test/ui/kept_test.dart
FEATURE export | NA | kept files are already ordinary files on the phone that every app can read, and the file picker hands out the rest
FEATURE filter_sort | USED | lib/data/immich_http.dart, lib/ui/albums_page.dart, lib/core/since.dart | own, shared and rule tabs, album search by name, albums sorted by name, photos newest first; backup from a chosen date | tested: test/ui/gaps_test.dart
FEATURE persistence | USED | lib/data/keep_store.dart, lib/data/app_db.dart | kept albums, the download queue, the server and every switch are kept in SQLite | tested: test/core/keep_engine_test.dart
FEATURE first_run | USED | lib/ui/connect_page.dart, lib/ui/help_page.dart | what the app does, connect, pick an album; no permission asked | tested: test/data/albums_http_test.dart
FEATURE limits_stated | USED | lib/ui/album_page.dart, lib/ui/cap_dialog.dart, lib/ui/settings_page.dart | size shown before keeping, refused with both figures when the phone lacks room, a storage limit that says what it will remove | tested: test/core/keep_engine_test.dart
FEATURE recovery | USED | lib/core/keep_engine.dart, lib/data/immich_http.dart, lib/background/background.dart | resumed downloads and uploads, retry with backoff, a task that survives reboot, Download again | tested: test/data/albums_http_test.dart
FEATURE keyboard | USED | lib/ui/connect_page.dart, lib/ui/help_page.dart | Material controls in reading order, Enter on the key field connects | tested: test/ui/kept_test.dart
FEATURE labels_a11y | USED | lib/ui/album_page.dart, lib/ui/kept_page.dart, lib/ui/help_page.dart | tooltips on icon buttons, names on pictures, live region on the notice | tested: test/ui/kept_test.dart
FEATURE responsive | USED | lib/ui/backup_page.dart, lib/ui/album_page.dart, lib/ui/kept_page.dart | lists and grids scroll and follow the width; screens captured at font scale 1.0 and 2.0 | tested: test/ui/kept_test.dart
FEATURE presenter_fallback | NA | it shows the person's own photos; there is no presenting mode and no hosted copy
FEATURE copy_plain | USED | lib/ui/kept_page.dart, lib/core/backup_status.dart | plain sentences, stored errors translated before they are shown | tested: test/core/backup_status_test.dart
FEATURE consistency | USED | lib/ui/app.dart | one seed colour builds the light and dark themes, one bottom bar | tested: test/ui/status_card_test.dart
FEATURE input_safety | USED | lib/data/server_url.dart, lib/core/keep_engine.dart | the address is parsed and the key's permissions read before either is saved; album names are made safe folder names | tested: test/core/keep_engine_test.dart

GAP_ROUND 1 | agents=3 | angles=failures and data safety,screens copy and demo,accessibility and settings | found=19 | fixed=19 | report=docs/gap/review-round-1.md
GAP_ROUND 2 | agents=3 | angles=failures and data safety,screens and copy,accessibility and settings | found=31 | fixed=31 | report=docs/gap/review-round-2.md
GAP_ROUND 3 | agents=3 | angles=failures and data safety,screens and copy,accessibility and settings | found=27 | fixed=27 | report=docs/gap/review-round-3.md
GAP_ROUND 4 | agents=3 | angles=failures and data safety,screens and copy,accessibility and settings | found=3 | fixed=3 | report=docs/gap/review-round-4.md
GAP_ROUND 5 | agents=3 | angles=data safety,screens and copy,settings and state | found=0 | fixed=0 | report=docs/gap/review-round-5.md

*Before this round, four single-reviewer passes ran (docs/gap/gap-round-1.md to gap-round-4.md). They are kept as history and are not counted, since a round needs three reviewers.*
