# Earlier versions: what was measured and what broke

Versions 1.0 and 1.1 were upload only. These are their records; the upload code they measured is what "Back up this phone" still runs.

## Measured

**Version 1.1, app left and screen off** ([device-runs.md](test-runs/device-runs.md), Immich v4.0.1, battery unplugged, deep doze forced, upload capped at 200 KB/s)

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
| Photos on the phone, and photos that exist only on the server | 240 and 8 | [e2e-verify.json](test-runs/e2e-verify.json) |
| App force-stopped when the server held | 80 assets | [kill.json](test-runs/kill.json) |
| Queue copied right after the kill | 72 done, 1 in flight, 167 pending | [queue-after-kill.json](test-runs/queue-after-kill.json) |
| WorkManager started the process again | 229 ms after the force stop | [kill-restart-log.txt](test-runs/kill-restart-log.txt) |
| Server assets at the end | 248, with 248 distinct checksums, 0 missing, 0 extra, 0 renamed | [e2e-verify.json](test-runs/e2e-verify.json) |
| Queue at the end | 240 done, none answered "duplicate" by the server | [queue-final.json](test-runs/queue-final.json) |

**Thumbnail cache, naive against bounded** (median of 3 runs each, `tools/summarize_runs.py`)

| | Naive | Bounded | Source |
|---|---|---|---|
| Peak total PSS | 279,887 KB | 204,358 KB (27.0% less) | [scroll-summary.json](test-runs/scroll-summary.json) |
| Peak native heap | 134,944 KB | 61,040 KB (54.8% less) | [scroll-summary.json](test-runs/scroll-summary.json) |
| Janky frames | 12.15% | 9.75% | [scroll-summary.json](test-runs/scroll-summary.json) |
| Raster time, 95th percentile | 20.44 ms | 18.61 ms | [scroll-summary.json](test-runs/scroll-summary.json) |
| Tiles holding a picture mid fling | 53.2% | 34.8% | [scroll-summary.json](test-runs/scroll-summary.json) |

**Hashing 400 photos** (SHA-1, [isolate-hash.json](test-runs/isolate-hash.json))

| | On the UI isolate | In a background isolate |
|---|---|---|
| Longest gap between two frames | 3756 ms | 44.4 ms |
| Frames drawn while hashing | 3 | 183 |
| Total time | 3894 ms | 6100 ms |

The 1.1 upload run can be watched: [clip](demo.mp4), [captions as text](demo-transcript.md).

## What broke

Found by running 1.1 on an emulator against a real server; the unit tests had passed with all of them.

- **Connect failed on every real Immich v4 server.** The key probe sent an empty checksum list, which the server answers with a 500.
- **The long run never started in a release build.** Nothing imported the background entry point, so the compiler left it out. `lib/main.dart` now exports it, and a test fails without that line.
- **Large uploads over https only ever timed out** behind a test https proxy. The server's answer is chunked with no length, and the app waited for the connection to close.
- **A photo read again was listed as sent before**, after the location permission changed its bytes. The list now matches the queue by checksum too.
- **The "Fix" button for hidden location opened a settings page with no location switch.** It now asks Android for the permission again.
- Smaller ones: the connect error sat under the key field whatever it was about, the http box came pre-ticked for an https server, and the certificate fingerprint wrapped in the middle of a byte.

Found earlier, with version 1.0:

- **The upload job closed the screen's database.** sqflite hands every caller in the process the same native connection. When the WorkManager job closed its handle at the end of a run, the screen threw `database_closed` on its next poll. Each side now opens its own connection (`singleInstance: false` in `lib/data/app_db.dart`). `integration_test/db_connections_test.dart` fails with `database_closed` on the old default and passes now ([db-connections.txt](test-runs/db-connections.txt)).
- **Two connections stalled each other.** sqflite's Android side runs every statement of every connection on one shared worker thread. A `BEGIN IMMEDIATE` waiting for the other side's write lock then blocked the very statement that would release it, until the busy timeout ended. The same test runs 30 concurrent replaces of 200 rows. With one thread the future had not completed after 40 s. With four threads it completes in 9360 ms ([db-connections.txt](test-runs/db-connections.txt)). Writes also retry while the lock is busy (`lib/data/busy_retry.dart`, `test/data/busy_retry_test.dart`).
- **Two scans deleted each other's photos.** The screen and the WorkManager job each scan MediaStore and then remove the rows their own scan did not see. Each one removed the rows the other had just written, so after Connect the app showed 0 photos on the phone although all 240 files were still there. A row now keeps the highest scan generation that saw it, and only older rows are removed (`MAX(...)` and `<` in `lib/data/app_db.dart`). A test runs the two scans interleaved on two connections. It reads 0 rows with the old statements and 200 with the fix ([db-connections.txt](test-runs/db-connections.txt)). Found while recording the demo clip.
- **The photo listing blocked the main thread for 11,484 ms.** The first MediaStore plugin answered "list the library" inside the method channel handler, which runs on the Android main thread, and it read EXIF for every photo. A Perfetto trace and StrictMode found it. The work moved to a thread pool and reads pages of 400. The before and after numbers are in [anr-drill.md](anr-drill.md). No ANR dialog appeared in the drill, and the doc says why.
- **The bounded cache fills fewer tiles mid fling.** It cuts memory and does not make frame times worse. The price is that 34.8% of tiles held a picture during a fling against 53.2%. It is a trade, not a free win.
- **Hashing in an isolate is slower in total.** It keeps the UI drawing (44.4 ms longest gap against 3756 ms) and takes 6100 ms against 3894 ms for the same files.
- **Two runners uploaded the same photos.** The periodic WorkManager job starts at once when it is registered, next to the one queued by the Connect button. The server's checksum check kept the result correct, and the traffic doubled. The periodic job now waits one period (`lib/background/background.dart`); the queue copy in `queue-after-kill.json` shows no photo answered as a duplicate before the kill.
