# The main thread drill

A deliberate main thread block, found with the tools Android gives you, fixed, and measured before and after. Every number is read from a file in `docs/test-runs/anr/`.

## What happened

With 2200 photos on the emulator, the first build of the MediaStore plugin answered the "list the library" call inside the method channel handler. A channel handler runs on the Android main thread, so the whole listing ran there. The build is reproduced on purpose with `--dart-define=MEDIA_THREAD=main`.

## How it was found

1. **Choreographer.** Both captures carry `Choreographer: Skipped 66 frames!` and `Skipped 48 frames!` (67 and 47 in the fixed run) in the first two seconds. That is the debug engine starting up and says nothing about the block, which is why the next three signals are the ones that decide it.
2. **A Perfetto trace** (`tools/anr_drill.py` records one with the app's own slices enabled, `tools/trace_slices.py` reads it). `blocked-trace-summary.json` holds one `stillferry.media.page` slice of 11484 ms, and the flag `on_main_thread` is 1. The slice that encloses it, `DartMessenger#handleMessageFromDart on dev.exalt24.stillferry/media`, is 11576 ms on the same thread.
3. **StrictMode** (debug builds turn it on in `MainActivity.kt`). `blocked-logcat.txt` has `DiskReadViolation` reports of about 11566 ms, and the stack in them names the line: `ExifInterface.initForFilename`, called from `orientationSwapsAxes` (`StillferryMediaPlugin.kt:263`), called from `page`, called from the channel handler.
4. **Input.** While the main thread was blocked the system refused 13 of the script's one per second taps (`InputDispatcher: Not sending touch gesture ... NO_INPUT_CHANNEL`), against 2 in the fixed run, both of them during start up.

The cause is two things multiplied: one EXIF read per photo (the orientation decides whether a photo is laid out wide or tall), and a single call that asked for the whole library (`limit=100000`).

## The fix

The channel handler no longer does the work. `StillferryMediaPlugin.runAsync` hands it to a four thread pool and answers on the main thread, and the scan asks for pages of 400 rows.

| | Blocked build | Fixed build |
|---|---|---|
| Listing slices | 1, 11484 ms | 6, from 974 to 2304 ms |
| Where they ran | the main thread | pool threads, none on the main thread |
| Longest main thread frame slice (Perfetto) | 145.7 ms | 123.6 ms |
| First two frames drawn by the system (`dumpsys gfxinfo`, 50th percentile) | 4950 ms | 150 ms |
| Taps refused during the 25 s capture | 13 | 2 |

Sources: `blocked-trace-summary.json`, `fixed-trace-summary.json`, `*-logcat.txt`, `*-gfxinfo.txt`.

## What this does not show

- No ANR dialog appeared in the blocked run: there is no `ANR in` line in the log. The app's window had not yet received an input channel while it was blocked, so the system never had an unanswered input event to time out on. The block is 2.3 times the 5000 ms input timeout, so a warm window would be exposed to it.
- The fix moves the work, it does not shorten it. The six pool slices add up to about 10.8 s, close to the 11.5 s the single call took. The app is responsive while they run, and the listing is no faster. Reading the orientation lazily, only for the photos that reach the screen, is the next change.
- The emulator reads files slowly. A phone with flash storage will show shorter blocks, and the same shape.

## Reproduce

```bash
flutter build apk --debug --dart-define=MEDIA_THREAD=main     # the blocked build
adb install -r -g build/app/outputs/flutter-apk/app-debug.apk
adb shell pm clear dev.exalt24.stillferry && adb shell pm grant dev.exalt24.stillferry android.permission.READ_MEDIA_IMAGES
python tools/anr_drill.py --label blocked --out docs/test-runs/anr --serial emulator-5554
pip install perfetto
python tools/trace_slices.py docs/test-runs/anr/blocked-trace.pftrace
```

Build without the define for the fixed build and use `--label fixed`. The traces are about 30 MB each and are not committed; the summaries are.
