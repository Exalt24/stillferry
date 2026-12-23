# Stillferry

[![CI](https://github.com/Exalt24/stillferry/actions/workflows/ci.yml/badge.svg)](https://github.com/Exalt24/stillferry/actions/workflows/ci.yml)

Android app that finishes backing up your photos and videos to your own [Immich](https://immich.app) server, with the app closed and the screen off, and shows you which files are not there yet and why. It is a companion to the official Immich app, not a replacement.

![Stillferry on an Android emulator: 90 photos not yet backed up, connecting an Immich server, the backup carrying on after the app is left, the finished notification, then All 90 files on your server.](docs/demo.gif)

*Version 1.1: the release build on an Android 14 emulator against a real Immich v4.0.1 server, with 90 generated photos and the upload slowed to 400 KB/s. Parts are sped up (the closed-app upload 40x). [Full quality clip](docs/demo.mp4), [captions as text](docs/demo-transcript.md).*

## What it does

- Sends everything in one run that keeps going after you leave the app: a user initiated data transfer job on Android 14 and later, a foreground service below. A notification shows the progress and has a Stop button.
- Photos and videos, with the location the camera stored in them.
- Large files go in pieces through Immich's resumable upload (v4), so a dropped connection costs one 8 MB piece and not the whole video.
- Says "all files on your server" only after the server has confirmed every checksum. Otherwise it lists each missing file with its reason.
- Never sends a file the server already has, so it can run beside the official app. It never changes or deletes anything on the phone.
- Back up everything, or only what was taken on or after a date you choose. The card and the list say how many older files are left out, and the "all safe" mark is not shown while any of them is missing from the server.
- HTTPS by default. Plain HTTP only for home network and VPN addresses, after you allow it. A self signed certificate is accepted only after you have seen its fingerprint.

It does not do albums, search, sharing, editing or two way sync. The Immich app does those.

## Measured results

Every figure comes from a file in `docs/test-runs/`. All runs are on an Android emulator with generated files.

**Version 1.1, app left and screen off** ([device-runs.md](docs/test-runs/device-runs.md), Immich v4.0.1, battery unplugged, deep doze forced, upload capped at 200 KB/s)

| Run | On the server when the app was left | All 600 photos there after about | Checksums |
|---|---|---|---|
| Android 14, 118.7 MB | 13 | 12 minutes | all 600 match |
| Android 14, 184.5 MB | 52 | 18 minutes | all 600 match |
| Android 13, 184.5 MB | 0 | 19 minutes | all 600 match |

The same file records a 68 MB video that survived dropped connections, an app crash and a force stop, location kept byte for byte, no duplicates beside the official Immich app 4.0.1 in either order, and a backup over https with a self signed certificate.

**Version 1.0.** The kill, scroll, memory, hashing and main thread numbers below were measured with version 1.0 against Immich v3.4.2: scroll and hashing on an Android 14 x86_64 emulator with software rendering, 2200 photos and a profile build; the upload run with 240 photos and a debug build.

**Upload that survives a kill** (`tools/e2e.py`, Immich v3.4.2 on `10.0.2.2`)

| Step | Result | File |
|---|---|---|
| Photos on the phone, and photos that exist only on the server | 240 and 8 | [e2e-verify.json](docs/test-runs/e2e-verify.json) |
| App force-stopped when the server held | 80 assets | [kill.json](docs/test-runs/kill.json) |
| Queue copied right after the kill | 72 done, 1 in flight, 167 pending | [queue-after-kill.json](docs/test-runs/queue-after-kill.json) |
| WorkManager started the process again | 229 ms after the force stop | [kill-restart-log.txt](docs/test-runs/kill-restart-log.txt) |
| Server assets at the end | 248, with 248 distinct checksums, 0 missing, 0 extra, 0 renamed | [e2e-verify.json](docs/test-runs/e2e-verify.json) |
| Queue at the end | 240 done, none answered "duplicate" by the server | [queue-final.json](docs/test-runs/queue-final.json) |

**Thumbnail cache, naive against bounded** (median of 3 runs each, `tools/summarize_runs.py`)

| | Naive | Bounded | Source |
|---|---|---|---|
| Peak total PSS | 279,887 KB | 204,358 KB (27.0% less) | [scroll-summary.json](docs/test-runs/scroll-summary.json) |
| Peak native heap | 134,944 KB | 61,040 KB (54.8% less) | [scroll-summary.json](docs/test-runs/scroll-summary.json) |
| Janky frames | 12.15% | 9.75% | [scroll-summary.json](docs/test-runs/scroll-summary.json) |
| Raster time, 95th percentile | 20.44 ms | 18.61 ms | [scroll-summary.json](docs/test-runs/scroll-summary.json) |
| Tiles holding a picture mid fling | 53.2% | 34.8% | [scroll-summary.json](docs/test-runs/scroll-summary.json) |

**Hashing 400 photos** (SHA-1, [isolate-hash.json](docs/test-runs/isolate-hash.json))

| | On the UI isolate | In a background isolate |
|---|---|---|
| Longest gap between two frames | 3756 ms | 44.4 ms |
| Frames drawn while hashing | 3 | 183 |
| Total time | 3894 ms | 6100 ms |

## What broke

Found by running 1.1 on an emulator against a real server; the unit tests had passed with all of them.

- **Connect failed on every real Immich v4 server.** The key probe sent an empty checksum list, which the server answers with a 500.
- **The long run never started in a release build.** Nothing imported the background entry point, so the compiler left it out. `lib/main.dart` now exports it, and a test fails without that line.
- **Large uploads over https only ever timed out** behind a test https proxy. The server's answer is chunked with no length, and the app waited for the connection to close.
- **A photo read again was listed as sent before**, after the location permission changed its bytes. The list now matches the queue by checksum too.
- **The "Fix" button for hidden location opened a settings page with no location switch.** It now asks Android for the permission again.
- Smaller ones: the connect error sat under the key field whatever it was about, the http box came pre-ticked for an https server, and the certificate fingerprint wrapped in the middle of a byte.

Found earlier, with version 1.0:

- **The upload job closed the screen's database.** sqflite hands every caller in the process the same native connection. When the WorkManager job closed its handle at the end of a run, the screen threw `database_closed` on its next poll. Each side now opens its own connection (`singleInstance: false` in `lib/data/app_db.dart`). `integration_test/db_connections_test.dart` fails with `database_closed` on the old default and passes now ([db-connections.txt](docs/test-runs/db-connections.txt)).
- **Two connections stalled each other.** sqflite's Android side runs every statement of every connection on one shared worker thread. A `BEGIN IMMEDIATE` waiting for the other side's write lock then blocked the very statement that would release it, until the busy timeout ended. The same test runs 30 concurrent replaces of 200 rows. With one thread the future had not completed after 40 s. With four threads it completes in 9360 ms ([db-connections.txt](docs/test-runs/db-connections.txt)). Writes also retry while the lock is busy (`lib/data/busy_retry.dart`, `test/data/busy_retry_test.dart`).
- **Two scans deleted each other's photos.** The screen and the WorkManager job each scan MediaStore and then remove the rows their own scan did not see. Each one removed the rows the other had just written, so after Connect the app showed 0 photos on the phone although all 240 files were still there. A row now keeps the highest scan generation that saw it, and only older rows are removed (`MAX(...)` and `<` in `lib/data/app_db.dart`). A test runs the two scans interleaved on two connections. It reads 0 rows with the old statements and 200 with the fix ([db-connections.txt](docs/test-runs/db-connections.txt)). Found while recording the demo clip.
- **The photo listing blocked the main thread for 11,484 ms.** The first MediaStore plugin answered "list the library" inside the method channel handler, which runs on the Android main thread, and it read EXIF for every photo. A Perfetto trace and StrictMode found it. The work moved to a thread pool and reads pages of 400. The before and after numbers are in [docs/anr-drill.md](docs/anr-drill.md). No ANR dialog appeared in the drill, and the doc says why.
- **The bounded cache fills fewer tiles mid fling.** It cuts memory and does not make frame times worse. The price is that 34.8% of tiles held a picture during a fling against 53.2%. It is a trade, not a free win.
- **Hashing in an isolate is slower in total.** It keeps the UI drawing (44.4 ms longest gap against 3756 ms) and takes 6100 ms against 3894 ms for the same files.
- **Two runners uploaded the same photos.** The periodic WorkManager job starts at once when it is registered, next to the one queued by the Connect button. The server's checksum check kept the result correct, and the traffic doubled. The periodic job now waits one period (`lib/background/background.dart`); the queue copy in `queue-after-kill.json` shows no photo answered as a duplicate before the kill.

## How it is built

```mermaid
flowchart LR
  MS[MediaStore] --> K[Kotlin plugin<br/>permission, pages, thumbnails]
  K -->|method channel| D[Dart core<br/>day grouping, queue, SHA-1]
  D --> DB[(SQLite<br/>local, remote, uploads)]
  D --> UI[Sliver grid, sticky days,<br/>scrubber, bounded cache]
  BG[Backlog job or service] --> Q[Upload queue]
  WM[WorkManager, every 15 min] --> Q
  DB --- Q
  Q -->|bulk-upload-check, /assets, /uploads| I[Immich server]
```

The layers, the queue states and the cache options are written up in [docs/architecture.md](docs/architecture.md). The pure Dart core has no Flutter or I/O imports, so the queue is tested with in-memory stand-ins. The Immich calls the app makes, with the response shapes it relies on, are in [docs/vendor-contract/](docs/vendor-contract/).

## Run it

You need Flutter 3.50.2, Docker, the Android SDK (platform tools and an emulator image) and Python 3.

```bash
git clone https://github.com/Exalt24/stillferry && cd stillferry
python -m pip install pillow numpy
python tools/make_photos.py --count 2200 --out build/photos      # generated JPEGs with EXIF dates
cd server && cp .env.example .env && docker compose up -d && python bootstrap.py && cd ..   # Immich v4.0.1 and an API key
```

`bootstrap.py` waits for the server, creates a throwaway admin account and writes an API key to `server/.api-key` (git ignored). The server holds generated photos only.

Then start an emulator, push the photos and run the app. The server is reachable from the emulator at `10.0.2.2:2283`.

```bash
python tools/push_photos.py build/photos          # pushes the folder, waits until MediaStore lists every file
flutter run -d emulator-5554                       # debug build
```

In the app, press Connect, enter `http://10.0.2.2:2283` and the key from `server/.api-key`, tick the box that allows http, and press Connect. The backup starts at once and the card at the top shows where it stands. To try it with your own server, make the key in Immich with the permissions `asset.read`, `asset.view`, `asset.upload` and `server.about`.

Two build switches reproduce the measured "before" builds: `--dart-define=CACHE_MODE=naive` (the first thumbnail cache) and `--dart-define=MEDIA_THREAD=main` (the listing on the main thread).

To repeat the kill and resume run, push 240 photos, seed the server with the 8 server only ones, then `python tools/e2e.py kill-at 80 --snapshot-out docs/test-runs/queue-after-kill.json` while pressing Connect in the app (the recorded run was made with version 1.0), and finish with `python tools/e2e.py verify --device <folder> --keep 240 --remote-only <folder>`. The commands are listed at the top of `tools/e2e.py`.

## Tests

```bash
dart format --output=none --set-exit-if-changed .
flutter analyze
flutter test
```

The last run printed `All tests passed!` with 115 tests, no analyzer issues and a clean format check ([docs/test-runs/unit-tests.txt](docs/test-runs/unit-tests.txt)).

Beyond the unit and widget tests:

- `test/core/upload_property_test.dart` runs seeded random worlds (duplicate content, photos the server already holds, refused files, network faults, a flaky Wi-Fi gate, process kills) and requires the queue to converge with no photo uploaded twice.
- `test/core/day_grouping_test.dart` and `test/ui/timeline_layout_test.dart` hold seeded property tests for the day grouping and for the scrubber layout against the real laid out scroll extent.
- `python tools/mutate.py` applies 52 one line mutants to the sources, one at a time, and requires the suite to fail on every one. The last pass caught all of them ([docs/test-runs/mutation.json](docs/test-runs/mutation.json)).
- `integration_test/` holds the on-device runs: `flutter drive --profile` for the scroll timings, the isolate hashing test, and the database tests that need a real sqflite.
- `integration_test/help_webview_test.dart` tests the help screen, a real Android WebView inside a Flutter route (`lib/ui/help_page.dart`). Run with `flutter test integration_test/help_webview_test.dart -d emulator-5554`, it reads the page title and heading back through the page's own JavaScript and clicks a button inside the page. Both tests passed on the emulator, and the same run against a page with the heading changed and the button handler removed failed both ([docs/test-runs/integration-webview-run.txt](docs/test-runs/integration-webview-run.txt)). The three database tests in `integration_test/db_connections_test.dart` passed in the same session. `integration_test/since_setting_test.dart` drives the start date setting on the emulator with the real database: the picker, the queue both background runs build, the card counts and the http consent error.

## Limits

- Android 10 and later only. There is no iOS app.
- Emulator only. No real phone has run it, so battery, heat and a manufacturer's background restrictions (the usual cause of stopped backups) are untested. Doze was forced with `adb`, on emulators with Android 13 and 14.
- Upgrading from 1.0 leaves the copies 1.0 made without a location, and adds full copies beside them.
- Immich v4.0.1 for this version; version 1.0 was run against v3.4.2. On a v3 server large files go in one request and start over after a drop.
- Generated files only: JPEGs and H.264 MP4s. HEIC, RAW, motion photos and a real camera roll are outside the runs.
- One direction. No albums, no shared libraries, no delete or edit sync, and server only photos are shown as thumbnails and are not downloaded.
- Android starts the long run only while the app is on screen. New photos taken later are picked up by a periodic job, about every 15 minutes at best, and Android can delay it.
- A Stop from Android's own task manager, or force stopping the app, ends the run until you open the app and press Back up now.
- The sign in is an API key typed by hand.
- No public store listing. Version 1.0 was sent to a Google Play closed test; 1.1 has not been uploaded anywhere. The release bundle is signed with a local upload key ([docs/release.md](docs/release.md)); a fresh clone without that key signs with the debug key.

## Stack

Flutter 3.50.2 and Dart 3.14, a Kotlin platform channel plugin (MediaStore, `loadThumbnail`, runtime permissions, `android.os.Trace`), a user initiated data transfer job and a foreground service in Kotlin, WorkManager through the `workmanager` package, SQLite through `sqflite`, `crypto` for SHA-1, `Isolate.run` for background hashing, Immich v4 over its REST API, Docker Compose for the server, GitHub Actions for CI.

## License

MIT, see [LICENSE](LICENSE).
