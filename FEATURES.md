# Feature standard

FEATURE intake | NA | the app reads the server's albums and the phone's media library; the only typed input is a server address and a key
FEATURE intake_shapes | NA | nothing is handed to the app; it takes whatever the albums and MediaStore list
FEATURE intake_feedback | USED | lib/ui/connect_page.dart, lib/ui/kept_page.dart | connect errors beside the button as a live region, one notice line saying what holds downloads up | tested: test/ui/kept_test.dart
FEATURE undo | USED | lib/ui/album_page.dart, lib/ui/kept_page.dart, lib/core/keep_engine.dart | stop keeping asks first with the space it frees; a large removal waits and offers Keep the files; sign out asks first and deletes no file | tested: test/core/keep_engine_test.dart
FEATURE empty_state | USED | lib/ui/albums_page.dart, lib/ui/kept_page.dart, lib/ui/album_page.dart, lib/ui/not_backed_up_page.dart | no albums yet, nothing kept yet, this album is empty, everything is on your server | tested: test/ui/kept_test.dart
FEATURE loading_state | USED | lib/ui/albums_page.dart, lib/ui/album_page.dart, lib/ui/backup_page.dart | progress bar while albums load and downloads wait, spinner on one album | tested: test/ui/status_card_test.dart
FEATURE error_state | USED | lib/keep_controller.dart, lib/ui/kept_page.dart, lib/core/backup_status.dart | one plain sentence per failure with the action that fixes it, a missing key permission named | tested: test/ui/kept_test.dart
FEATURE progress_cancel | USED | lib/background/backlog.dart, lib/ui/kept_page.dart | done of total and the file name in the notification, Stop on it and Resume in the app | tested: test/ui/kept_test.dart
FEATURE wait_feedback | USED | lib/ui/kept_page.dart, lib/core/backup_status.dart | waiting for the network or the charger, items left to download | tested: test/ui/kept_test.dart
FEATURE export | NA | kept files are already ordinary files in Pictures/Stillferry that every app can read
FEATURE filter_sort | USED | lib/ui/albums_page.dart, lib/core/since.dart, lib/ui/not_backed_up_page.dart | own and shared albums apart, sorted by name; backup from a chosen date with left out files listed | tested: test/core/since_test.dart
FEATURE persistence | USED | lib/data/keep_store.dart, lib/data/app_db.dart | kept albums, the download queue, the server and every switch are kept in SQLite | tested: test/core/keep_engine_test.dart
FEATURE first_run | USED | lib/ui/connect_page.dart, lib/ui/help_page.dart | what the app does, connect, pick an album; no permission asked | tested: test/data/albums_http_test.dart
FEATURE limits_stated | USED | lib/ui/album_page.dart | size shown before keeping, refused with both figures when the phone lacks room | tested: test/core/keep_engine_test.dart
FEATURE recovery | USED | lib/core/keep_engine.dart, lib/data/immich_http.dart, lib/background/background.dart | resumed downloads and uploads, retry with backoff, a task that survives reboot, Download again | tested: test/data/albums_http_test.dart
FEATURE keyboard | USED | lib/ui/connect_page.dart, lib/ui/help_page.dart | Material controls in reading order, Enter on the key field connects | tested: test/ui/kept_test.dart
FEATURE labels_a11y | USED | lib/ui/album_page.dart, lib/ui/kept_page.dart, lib/ui/help_page.dart | tooltips on icon buttons, names on pictures, live region on the notice | tested: test/ui/kept_test.dart
FEATURE responsive | USED | lib/ui/backup_page.dart, lib/ui/album_page.dart, lib/ui/kept_page.dart | lists and grids scroll and follow the width; screens captured at font scale 1.0 and 2.0 | tested: test/ui/kept_test.dart
FEATURE presenter_fallback | NA | it shows the person's own photos; there is no presenting mode and no hosted copy
FEATURE copy_plain | USED | lib/ui/kept_page.dart, lib/core/backup_status.dart | plain sentences, stored errors translated before they are shown | tested: test/core/backup_status_test.dart
FEATURE consistency | USED | lib/ui/app.dart | one seed colour builds the light and dark themes, one bottom bar | tested: test/ui/status_card_test.dart
FEATURE input_safety | USED | lib/data/server_url.dart, lib/core/keep_engine.dart | the address is parsed and the key's permissions read before either is saved; album names are made safe folder names | tested: test/core/keep_engine_test.dart

GAP_ROUND 1 | agents=1 | angles=device screens,copy,accessibility | found=3 | fixed=3 | report=docs/gap/gap-round-1.md
GAP_ROUND 2 | agents=1 | angles=certificate,help,ledger | found=0 | fixed=0 | report=docs/gap/gap-round-2.md

*The two gap rounds above swept version 1.1. No gap round has swept the 2.0 screens yet.*
