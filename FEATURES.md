# Feature standard

FEATURE intake | NA | the app reads the phone's media library itself; the only typed input is a server address and a key
FEATURE intake_shapes | NA | nothing is handed to the app; it takes whatever photos and videos MediaStore lists
FEATURE intake_feedback | USED | lib/ui/settings_page.dart, lib/ui/app.dart | connect errors beside the button as a live region, status card live region, notice bar | tested: test/ui/status_card_test.dart
FEATURE undo | USED | lib/ui/settings_page.dart | sign out asks first and names the consequence; nothing on the phone or server is deleted | tested: test/core/backup_status_test.dart
FEATURE empty_state | USED | lib/ui/app.dart, lib/ui/not_backed_up_page.dart | no photos yet, and everything is on your server | tested: test/core/backup_status_test.dart
FEATURE loading_state | USED | lib/ui/app.dart, lib/ui/help_page.dart | spinner while loading, progress bar while checking and backing up | tested: test/ui/status_card_test.dart
FEATURE error_state | USED | lib/core/backup_status.dart, lib/app_controller.dart | one plain sentence per failure with the action that fixes it | tested: test/core/backup_status_test.dart
FEATURE progress_cancel | USED | lib/ui/app.dart, lib/background/backlog_run.dart | done of total, elapsed time in the notification, Stop keeps what was sent | tested: test/background/backlog_run_test.dart
FEATURE wait_feedback | USED | lib/core/backup_status.dart, lib/app_controller.dart | Reading, N of M read, Asking your server, Connecting | tested: test/core/backup_status_test.dart
FEATURE export | NA | the files are the person's own originals, already on the phone and on their server
FEATURE filter_sort | USED | lib/core/since.dart, lib/core/day_grouping.dart, lib/ui/not_backed_up_page.dart | back up everything or only from a chosen date, with the left out files counted and listed; newest first with day headers and a scrubber; a list of only the files not on the server | tested: test/core/since_test.dart
FEATURE persistence | USED | lib/data/app_db.dart, lib/data/settings.dart | the queue, the server and both switches are kept in SQLite | tested: test/core/upload_engine_test.dart
FEATURE first_run | USED | lib/ui/app.dart, lib/ui/help_page.dart | permission page says what and why, the card offers Connect, help lists the steps | tested: test/core/backup_status_test.dart
FEATURE limits_stated | NA | the app sets no size or count limit; a file the server refuses is listed with that reason
FEATURE recovery | USED | lib/core/upload_engine.dart, lib/data/immich_http.dart | retry with backoff and resumable upload of large files | tested: test/data/resumable_upload_test.dart
FEATURE keyboard | USED | lib/ui/settings_page.dart, lib/ui/help_page.dart | Material controls in reading order, Enter on the key field connects | tested: test/ui/status_card_test.dart
FEATURE labels_a11y | USED | lib/ui/help_page.dart, lib/ui/app.dart | tooltips on icon buttons, labels on tiles, aria state on the help button | tested: test/ui/timeline_view_test.dart
FEATURE responsive | USED | lib/ui/app.dart, lib/ui/timeline_layout.dart | the card is capped and scrolls, the grid follows the width; checked in portrait, landscape and at a large font | tested: test/ui/timeline_layout_test.dart
FEATURE presenter_fallback | NA | it shows the person's own photos; there is no presenting mode and no hosted copy
FEATURE copy_plain | USED | lib/core/backup_status.dart | plain sentences, stored errors translated before they are shown | tested: test/core/backup_status_test.dart
FEATURE consistency | USED | lib/ui/app.dart | one seed colour builds the light and dark themes | tested: test/ui/status_card_test.dart
FEATURE input_safety | USED | lib/data/server_url.dart, lib/data/immich_http.dart | the address is parsed and the key tried against the server before either is saved | tested: test/data/server_url_test.dart

GAP_ROUND 1 | agents=1 | angles=device screens,copy,accessibility | found=3 | fixed=3 | report=docs/gap/gap-round-1.md
GAP_ROUND 2 | agents=1 | angles=certificate,help,ledger | found=0 | fixed=0 | report=docs/gap/gap-round-2.md
