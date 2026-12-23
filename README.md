# Stillferry

[![CI](https://github.com/Exalt24/stillferry/actions/workflows/ci.yml/badge.svg)](https://github.com/Exalt24/stillferry/actions/workflows/ci.yml)

Android app that keeps chosen albums from your own [Immich](https://immich.app) server on your phone, as ordinary files every app can use, with or without the server. It is an unofficial companion to the Immich app, not a replacement.

![Stillferry 2.0 on an Android emulator: the connect screen, the album list, an album switched to keep on this phone, the space used by kept albums, and the settings.](docs/keep.gif)

*Version 2.0: screens from the release build on an Android 14 emulator against a real Immich v4.0.1 server with generated files. Version 2.0 is not on any store yet.*

## What it does

- Lists your albums and the ones shared with you. Switch one on and its photos and videos are saved in `Pictures/Stillferry/<album>/`, as ordinary entries in the media library, so other apps and Android's Photo Picker can use them offline.
- Shows what it will take before it starts, and refuses when the phone does not have the room.
- Checks every file against the server's SHA-1, before and after it enters the media library. A large download continues where it stopped after a dropped network, a killed app or a reboot.
- Stays current, checking about every 15 minutes and on "Check now": new items arrive, and items removed from the album leave the phone. A removal of more than 20 files or more than half the album asks first.
- Deletes only files it saved itself, that no other kept album needs and that you have not edited. If the server does not answer, sends part of a list or refuses the key, nothing is removed.
- Saves a photo that is in two kept albums once. With photo access it also skips photos the phone already has. Keeping albums needs no photo permission.
- Wi-Fi only, only while charging, pause, and Stop on the progress notification.
- **Back up this phone** (in Settings, off on a new install) still sends new photos and videos to your server, everything or from a chosen date. It never uploads the kept folders.
- HTTPS by default. Plain HTTP only for home network and VPN addresses, after you allow it. A self signed certificate is accepted only after you have seen its fingerprint.

It does not browse your whole library, search, share, edit or sync changes made on the phone back to the server. The Immich app does those.

## Beside the official Immich app

Measured with its 4.0.1 release ([keep-spike.md](docs/test-runs/keep-spike.md)):

- It recognises kept files as already on your server and uploads nothing for your own albums.
- If you choose the folder of an album **shared with you** for its backup, it uploads copies into your library.
- Its **Free Up Space** moves kept files to the phone's trash when their folders are chosen for backup. Add the folders under its "Keep on device" first. Stillferry notices missing files and waits for you to ask before downloading them again.

## Measured results

Every figure comes from a file in `docs/test-runs/`. All runs are on an Android emulator with generated files.

**Version 2.0, keeping albums** ([keep-runs.md](docs/test-runs/keep-runs.md))

| Run | Result |
|---|---|
| 500 photos and 3 videos, process killed at 100 files | Restarted by Android, all 503 checksums match ([keep-verify.json](docs/test-runs/keep-verify.json)) |
| 90 MB video, network cut at 34 MB and a reboot at 55 MB | Continued both times, checksum matches ([keep-resume-video.json](docs/test-runs/keep-resume-video.json)) |
| Server stopped, key deleted, album deleted | No file removed in any of the three |
| 30 items removed from an album | Nothing deleted until confirmed |

Versions 1.0 and 1.1 measured uploading, scrolling, memory and hashing, and have their own list of what broke: [docs/history.md](docs/history.md).

## What broke

Found while building 2.0:

- **Moving a file between two kept folders hid the person's edit.** The move recorded the edited file's time as the original. The random-world test found it.
- **Finishing a finished download answered "gone".** Immich replies 404 to a `Range` past the end, so a complete part is now used as it is.

## How it is built

```mermaid
flowchart LR
  UI[Albums, Kept, Settings] --> E[Keep engine<br/>one file per SHA-1, removal guards]
  BG[Long job or service] --> E
  WM[WorkManager, every 15 min] --> E
  E --> DB[(SQLite<br/>kept albums and files)]
  E -->|albums, search, originals| I[Immich server]
  E --> K[Kotlin plugin<br/>Pictures/Stillferry]
  BG --> Q[Upload queue<br/>only when backup is on]
  WM --> Q
  Q -->|bulk-upload-check, /assets, /uploads| I
```

The layers, the queue states and the cache options are written up in [docs/architecture.md](docs/architecture.md). The pure Dart core has no Flutter or I/O imports, so the keep engine and the queue are tested with in-memory stand-ins. The Immich calls the app makes, with the response shapes it relies on, are in [docs/vendor-contract/](docs/vendor-contract/).

## Run it

You need Flutter 3.50.2, Docker, the Android SDK (platform tools and an emulator image), Python 3 and, for the video fixtures, ffmpeg.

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

In the app, enter `http://10.0.2.2:2283` and the key from `server/.api-key`, tick the box that allows http, and press Connect. Then open an album and switch on "Keep on this phone". To try it with your own server, make the key in Immich with the permissions `album.read`, `asset.read`, `asset.view`, `asset.download` and `server.about`, plus `asset.upload` if you turn on backup.

`python tools/keep_e2e.py seed --name Trip` puts 500 photos and 3 videos into an album, and `python tools/keep_e2e.py verify Trip` compares every file on the phone with the server's checksum.

Two build switches reproduce the measured "before" builds: `--dart-define=CACHE_MODE=naive` (the first thumbnail cache) and `--dart-define=MEDIA_THREAD=main` (the listing on the main thread).

To repeat the kill and resume run, push 240 photos, seed the server with the 8 server only ones, then `python tools/e2e.py kill-at 80 --snapshot-out docs/test-runs/queue-after-kill.json` while pressing Connect in the app (the recorded run was made with version 1.0), and finish with `python tools/e2e.py verify --device <folder> --keep 240 --remote-only <folder>`. The commands are listed at the top of `tools/e2e.py`.

## Tests

```bash
dart format --output=none --set-exit-if-changed .
flutter analyze
flutter test
```

The last run printed `All tests passed!` with 171 tests, no analyzer issues and a clean format check ([docs/test-runs/unit-tests.txt](docs/test-runs/unit-tests.txt)).

Beyond the unit and widget tests:

- `test/core/upload_property_test.dart` runs seeded random worlds (duplicate content, photos the server already holds, refused files, network faults, a flaky Wi-Fi gate, process kills) and requires the queue to converge with no photo uploaded twice.
- `test/core/day_grouping_test.dart` and `test/ui/timeline_layout_test.dart` hold seeded property tests for the day grouping and for the scrubber layout against the real laid out scroll extent.
- `test/core/keep_property_test.dart` runs 400 seeded random worlds for the sync: albums that change and vanish, a failing server, a person who edits and deletes, killed processes. Only unchanged files the app saved are ever deleted, a failed answer changes no album, and large removals wait.
- `python tools/mutate.py` applies 71 one line mutants to the sources, one at a time, and requires the suite to fail on every one. The last pass caught all of them ([docs/test-runs/mutation.json](docs/test-runs/mutation.json)).
- `integration_test/` holds the on-device runs: `flutter drive --profile` for the scroll timings, the isolate hashing test, and the database tests that need a real sqflite. `integration_test/keep_store_test.dart` checks the kept tables and what an upgrade from 1.1 does to the backup setting.
- `integration_test/help_webview_test.dart` tests the help screen, a real Android WebView inside a Flutter route (`lib/ui/help_page.dart`). Run with `flutter test integration_test/help_webview_test.dart -d emulator-5554`, it reads the page title and heading back through the page's own JavaScript and clicks a button inside the page. Both tests passed on the emulator, and the same run against a page with the heading changed and the button handler removed failed both ([docs/test-runs/integration-webview-run.txt](docs/test-runs/integration-webview-run.txt)). The three database tests in `integration_test/db_connections_test.dart` passed in the same session. `integration_test/since_setting_test.dart` drives the backup start date setting on the emulator with the real database: the picker, the queue both background runs build, the card counts and the http consent error.

## Limits

- Android 10 and later only. There is no iOS app.
- Emulator only. No real phone has run it, so battery, heat, a manufacturer's background restrictions and vendor galleries are untested. Doze was forced with `adb`, on emulators with Android 13 and 14.
- A photo in two kept albums lives in the folder of the album kept first, so a gallery shows the other folder without it.
- Android's Photo Picker lists kept photos by date. It does not list the folders as albums.
- After a reinstall Android no longer counts the old files as the app's own. Without photo access they are downloaded again beside them.
- A server must answer with the whole album before anything is removed. There is no storage cap yet, and no browsing of kept albums inside the app without the server.
- The upgrade from 1.1 needs a key with the two extra permissions before albums load.
- Upgrading from 1.0 leaves the copies 1.0 made without a location, and adds full copies beside them.
- Immich v4.0.1 for 1.1 and 2.0; version 1.0 was run against v3.4.2. On a v3 server large files go in one request and start over after a drop.
- Generated files only: JPEGs and H.264 MP4s. HEIC, RAW, motion photos and a real camera roll are outside the runs.
- One direction for albums. Nothing done on the phone changes the album on the server. Keeping was run on Android 14 only.
- Android starts the long run only while the app is on screen. New photos taken later are picked up by a periodic job, about every 15 minutes at best, and Android can delay it.
- A Stop from Android's own task manager, or force stopping the app, ends the run until you open the app again.
- The sign in is an API key typed by hand.
- No public store listing. Version 1.0 was sent to a Google Play closed test; 1.1 and 2.0 have not been uploaded anywhere. The release bundle is signed with a local upload key ([docs/release.md](docs/release.md)); a fresh clone without that key signs with the debug key.

## Stack

Flutter 3.50.2 and Dart 3.14, a Kotlin platform channel plugin (MediaStore reads and writes, `loadThumbnail`, runtime permissions, `android.os.Trace`), a user initiated data transfer job and a foreground service in Kotlin, WorkManager through the `workmanager` package, SQLite through `sqflite`, `crypto` for SHA-1, `Isolate.run` for background hashing, Immich v4 over its REST API, Docker Compose for the server, GitHub Actions for CI.

## License

MIT, see [LICENSE](LICENSE).
