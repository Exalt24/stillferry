# Stillferry

[![CI](https://github.com/Exalt24/stillferry/actions/workflows/ci.yml/badge.svg)](https://github.com/Exalt24/stillferry/actions/workflows/ci.yml)

Flutter Android client that uploads device photos to a self-hosted Immich server, with a smooth timeline grid.

![Stillferry on an Android emulator: the timeline of device photos grouped by day, a scrubber drag, then the upload from the phone to a real Immich server, with the badges turning from phone only to on the server.](docs/demo.gif)

*The release build on an Android emulator against a real Immich server, with generated sample photos; the upload part is shown at 4x speed. [Full quality clip](docs/demo.mp4), [captions as text](docs/demo-transcript.md).*

I killed the app in the middle of an upload. A real Immich v3.4.2 server still ended the run with exactly 248 assets and 248 distinct checksums, none missing and none extra ([docs/test-runs/e2e-verify.json](docs/test-runs/e2e-verify.json)).

## What it is

Stillferry reads the photo library through a small Kotlin MediaStore plugin, shows it as a virtualized day grid, and backs it up to Immich in the background with WorkManager. It was built around four questions a mobile photo client has to answer. How does a grid of thousands of photos stay inside a memory budget? How does an upload survive a kill? How do you keep hashing and listing off the main thread? How do you prove each answer with a number?

Everything runs against a real Immich server started from the official compose file in `server/`. The photos are generated test images with EXIF dates.

The permission flow was driven on the emulator. The first run asks to allow photos ([prompt](docs/screenshots/permission-prompt.png), [system dialog](docs/screenshots/permission-system-dialog.png)), and after a permanent denial the screen offers Open settings ([screenshot](docs/screenshots/permission-permanently-denied.png)).

## Measured results

Every figure comes from a file in `docs/test-runs/`. The scroll, memory, hashing and main thread numbers come from an Android 14 x86_64 emulator with software rendering, 2200 generated photos and a profile build. The upload run uses 240 generated photos and a debug build, because the queue is copied off the device with `run-as`.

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
  WM[WorkManager task] --> Q[Upload queue]
  DB --- Q
  Q -->|bulk-upload-check, POST /assets| I[Immich server]
```

The layers, the queue states and the cache options are written up in [docs/architecture.md](docs/architecture.md). The pure Dart core has no Flutter or I/O imports, so the queue is tested with in-memory stand-ins. The Immich calls the app makes, with the response shapes it relies on, are in [docs/vendor-contract/](docs/vendor-contract/).

## Run it

You need Flutter 3.50.2, Docker, the Android SDK (platform tools and an emulator image) and Python 3.

```bash
git clone https://github.com/Exalt24/stillferry && cd stillferry
python -m pip install pillow numpy
python tools/make_photos.py --count 2200 --out build/photos      # generated JPEGs with EXIF dates
cd server && cp .env.example .env && docker compose up -d && python bootstrap.py && cd ..   # Immich v3.4.2 and an API key
```

`bootstrap.py` waits for the server, creates a throwaway admin account and writes an API key to `server/.api-key` (git ignored). The server holds generated photos only.

Then start an emulator, push the photos and run the app. The server is reachable from the emulator at `10.0.2.2:2283`.

```bash
python tools/push_photos.py build/photos          # pushes the folder, waits until MediaStore lists every file
flutter run -d emulator-5554                       # debug build
```

In the app, open the settings (gear), enter `http://10.0.2.2:2283` and the key from `server/.api-key`, press Connect, then the upload button. The status line under the title shows how many photos are on the phone, how many are on the server and how many wait.

Two build switches reproduce the measured "before" builds: `--dart-define=CACHE_MODE=naive` (the first thumbnail cache) and `--dart-define=MEDIA_THREAD=main` (the listing on the main thread).

To repeat the kill and resume run, push 240 photos, seed the server with the 8 server only ones, then `python tools/e2e.py kill-at 80 --snapshot-out docs/test-runs/queue-after-kill.json` while pressing Connect in the app, and finish with `python tools/e2e.py verify --device <folder> --keep 240 --remote-only <folder>`. The commands are listed at the top of `tools/e2e.py`.

## Tests

```bash
dart format --output=none --set-exit-if-changed .
flutter analyze
flutter test
```

The last run printed `All tests passed!` with 70 tests, no analyzer issues and a clean format check ([docs/test-runs/unit-tests.txt](docs/test-runs/unit-tests.txt)).

Beyond the unit and widget tests:

- `test/core/upload_property_test.dart` runs seeded random worlds (duplicate content, photos the server already holds, refused files, network faults, a flaky Wi-Fi gate, process kills) and requires the queue to converge with no photo uploaded twice.
- `test/core/day_grouping_test.dart` and `test/ui/timeline_layout_test.dart` hold seeded property tests for the day grouping and for the scrubber layout against the real laid out scroll extent.
- `python tools/mutate.py` applies 35 one line mutants to the sources, one at a time, and requires the suite to fail on every one. The last pass caught all of them ([docs/test-runs/mutation.json](docs/test-runs/mutation.json)).
- `integration_test/` holds the on-device runs: `flutter drive --profile` for the scroll timings, the isolate hashing test, and the database tests that need a real sqflite.
- `integration_test/help_webview_test.dart` tests the help screen, a real Android WebView inside a Flutter route (`lib/ui/help_page.dart`). Run with `flutter test integration_test/help_webview_test.dart -d emulator-5554`, it reads the page title and heading back through the page's own JavaScript and clicks a button inside the page. Both tests passed on the emulator, and the same run against a page with the heading changed and the button handler removed failed both ([docs/test-runs/integration-webview-run.txt](docs/test-runs/integration-webview-run.txt)). The three database tests in `integration_test/db_connections_test.dart` passed in the same session.

## Limits

- Android only. There is no iOS app, no PHAsset code and no Mac in this setup, so nothing here claims iOS.
- Emulator only. The app was built and run on an Android emulator, so frame timings come from software rendering and cover neither GPU, battery, thermal limits nor a manufacturer's background restrictions.
- One server version: Immich v3.4.2 and its v3 API. Other versions were not tried.
- Generated photos only: 1600 by 1200 JPEGs. HEIC, RAW, video, Live Photos and a camera roll's size distribution are outside the runs.
- Photos only: no albums, no shared libraries, no delete or edit sync, and server only photos are shown as thumbnails and are not downloaded.
- "Resumable" means per photo: a kill during a file sends that file again from its start (the checksum check settles any file that had in fact arrived). There is no byte range resume.
- The kill in the measured run was `adb shell am force-stop`. WorkManager restarted the job on its own 229 ms later, so the run shows a restart after a kill and not a manual relaunch.
- The sign in uses an API key typed by hand. Plain HTTP is allowed only for the emulator's host address; that is the address the runs use.
- No Google Photos or iCloud interop and no store upload. The release bundle is signed with a local upload key ([docs/release.md](docs/release.md), [saved run](docs/test-runs/release-bundle.txt)); a fresh clone without that key signs with the debug key.

## Stack

Flutter 3.50.2 and Dart 3.14, a Kotlin platform channel plugin (MediaStore, `loadThumbnail`, runtime permissions, `android.os.Trace`), WorkManager through the `workmanager` package, SQLite through `sqflite`, `crypto` for SHA-1, `Isolate.run` for background hashing, Immich v3.4.2 over its REST API, Docker Compose for the server, GitHub Actions for CI.

## License

MIT, see [LICENSE](LICENSE).
