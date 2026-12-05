---
type: reference
updated: 2026-12-06
---

*How Stillferry is put together, one layer at a time. Every claim names the file that holds it.*

## Layers

| Layer | Files | What it owns |
|---|---|---|
| Platform channel | `packages/stillferry_media/` (Kotlin plugin plus a small Dart client) | The permission flow, MediaStore paging, thumbnails. |
| Core (pure Dart) | `lib/core/` | Day grouping, the upload queue state machine, SHA-1 hashing. No Flutter, no I/O. |
| Data | `lib/data/` | SQLite tables, the Immich HTTP client, the scan and hash service, settings. |
| Background | `lib/background/` | The WorkManager callback and the upload job it runs. |
| UI | `lib/ui/` | The sliver grid, the sticky day headers, the scrubber, the thumbnail cache, the sign in page. |

The core never imports the data layer. The queue talks to two interfaces, `UploadStore` and `ImmichApi`, plus a `RunGate` that says whether a run may continue (Wi-Fi, pause switch). The tests supply in-memory fakes, which is what makes the seeded property test in `test/core/upload_property_test.dart` possible.

## The platform channel

`StillferryMediaPlugin.kt` serves one method channel, `dev.exalt24.stillferry/media`.

- `permissionStatus`, `requestPermission`, `openAppSettings`: `READ_MEDIA_IMAGES` on Android 13 and later, `READ_EXTERNAL_STORAGE` below. A request that was refused and can no longer show a dialog reports `permanentlyDenied`, and the app then offers the system settings page instead of a dialog that would never appear.
- `page(offset, limit)`: a MediaStore query with `QUERY_ARG_LIMIT` and `QUERY_ARG_OFFSET`, newest first. Each row carries the EXIF orientation, so a rotated photo is laid out the right way round.
- `thumbnail(id, size)`: `ContentResolver.loadThumbnail`, re-encoded as JPEG.

Listing and thumbnail work runs on a four thread pool and answers on the main thread. The same plugin class is registered in the engine WorkManager starts, where there is no Activity: only the permission request needs one.

## Day grouping and the grid

`lib/core/day_grouping.dart` turns device rows and server rows into days. A photo that exists on both sides appears once, as `both`. A server photo with no device twin appears as `remote only`. A device photo the server does not hold is `local only`. The ordering is fully defined (newest day first, newest photo first inside a day, the key as the final tie break), so the same input always gives the same list.

`lib/ui/timeline_view.dart` builds a `CustomScrollView` with one `SliverMainAxisGroup` per day: a pinned `SliverPersistentHeader` and a `SliverGrid`. Only the tiles near the viewport exist at any moment. `lib/ui/timeline_layout.dart` computes every section offset from the counts alone, which is what the scrubber needs to jump to a position and to name the day under the thumb without building anything.

## The thumbnail cache

`lib/ui/thumbnail_cache.dart` holds thumbnail bytes (device photos through MediaStore, server only photos over HTTP with the API key) in a byte budget (24 MB by default) with least recently used eviction. Requests are tile sized, queued requests that scrolled out of view are cancelled, and the newest request loads first. `--dart-define=CACHE_MODE=naive` rebuilds the first implementation (no byte budget, every request 512 px, images decoded at full size, requests served in scroll order even for tiles that have already scrolled away) so the measured before and after builds come from one source tree.

## The upload queue

`lib/core/upload_engine.dart` is a state machine over `pending`, `inFlight`, `retryWait`, `done` and `failed`.

1. A run first calls `bulk-upload-check` with the SHA-1 of every candidate. Photos the server already holds are settled as `done` with the `duplicate` flag and nothing is sent.
2. Each accepted photo is leased (`inFlight` with a lease time), uploaded as multipart with the `x-immich-checksum` header, and settled by the answer: 201 is a new asset, 200 is a duplicate the server already had.
3. A network error, a timeout, a 5xx or a 429 sends the photo to `retryWait` with an exponential delay (capped at one hour). Twelve attempts end in `failed`.
4. A 401 or 403 stops the whole run and charges no photo an attempt, so a wrong key never burns through a queue.
5. Any other 4xx fails that photo for good.
6. After a kill the leases expire, `recoverStale` puts the entries back to `pending`, and the next run sends them again. The server settles any photo that had in fact arrived before the kill through the checksum check, so nothing is sent twice.

`lib/background/upload_job.dart` wires the engine to the real store and the real HTTP client and runs it inside a WorkManager task. WorkManager persists the task, so a force stop or a reboot does not lose it: it starts again the next time the app process is created.

## State on the phone

`lib/data/app_db.dart` keeps three tables in a SQLite file in WAL mode: `local_assets` (what MediaStore lists, plus the SHA-1 once computed), `remote_assets` (what the server reported) and `uploads` (the queue). The foreground engine and the WorkManager engine each open their own connection, and a busy timeout covers the moments both write.

## Hashing

`lib/core/sha1.dart` hashes files in chunks and `hashFilesInIsolate` runs a batch of 24 files on a background isolate (`Isolate.run`), so the UI isolate only receives the finished digests.
