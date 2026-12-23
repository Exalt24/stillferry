---
type: reference
updated: 2026-12-23
---

*How Stillferry is put together, one layer at a time. Every claim names the file that holds it.*

## Layers

| Layer | Files | What it owns |
|---|---|---|
| Platform channel | `packages/stillferry_media/` (Kotlin plugin plus a small Dart client) | Permissions, MediaStore paging, thumbnails, the files of kept albums, the long job and its notification. |
| Core (pure Dart) | `lib/core/` | The keep engine, the upload queue state machine, day grouping, the backup status, SHA-1 hashing. No Flutter. |
| Data | `lib/data/` | SQLite tables, the Immich HTTP client, the server address rules, the scan and hash service, settings. |
| Background | `lib/background/` | The backlog run and the periodic WorkManager job. |
| UI | `lib/ui/` | Connect, albums, one album, kept, settings, backup (grid, scrubber, status card, "not on server" list) and help. |

The core never imports the data layer. The queue talks to two interfaces, `UploadStore` and `ImmichApi`, plus a `RunGate` that says whether a run may continue (the pause switch). The tests supply in-memory stand-ins, which is what makes the seeded property test in `test/core/upload_property_test.dart` possible.

## The platform channel

`StillferryMediaPlugin.kt` serves one method channel, `dev.exalt24.stillferry/media`.

- Permissions: `READ_MEDIA_IMAGES` and `READ_MEDIA_VIDEO` (`READ_EXTERNAL_STORAGE` below Android 13). It also asks for `ACCESS_MEDIA_LOCATION`: without it Android hands the app a copy of each photo with the GPS position removed.
- `page(offset, limit)`: a MediaStore query over photos and videos, newest first.
- `thumbnail(id, size)`: `ContentResolver.loadThumbnail`, re-encoded as JPEG.
- A run lock, so only one Dart runner works the queue at a time.

## Keeping albums

`lib/core/keep_engine.dart` works through three interfaces (`KeepStore`, `KeepRemote`, `KeepDevice`), so the whole of it runs in tests with stand-ins.

- **One file per content.** `kept_members` holds what each kept album asks for; `kept_files` holds one row per SHA-1, however many albums ask for it. A file moves to another kept folder when the album that owned its folder goes.
- **Download queue.** A row is `waiting`, `retry`, `done`, `failed`, `elsewhere` (the phone already had those bytes), `lost` (removed from the phone by somebody else) or `changed` (edited). A download goes to a private part file, continued with `Range`, checked against the server's SHA-1, copied into `Pictures/Stillferry/<folder>/` as a pending media entry, checked again and only then published.
- **Adoption.** Before fetching, a file the app already wrote with the same bytes is taken back: after a kill between publishing and noting it, or when an album is kept again.
- **Sync guards.** Any failed call changes nothing. A list shorter than the album's own count removes nothing. A removal of more than 20 items or more than half the album is held until the person answers, and the answer covers exactly the ids that were asked about.
- **Deleting.** Only a `done` row, only through the app's own media entry, only when the bytes still match.

`Backlog.kt` starts the same long job for downloads and uploads; `backlogMain` keeps albums first, then backs up if that is on. After a reboot a one-off WorkManager task, and after that the 15 minute one, finish what is left. Each queue has its own run lock.

Tables added in schema 3: `kept_albums`, `kept_members`, `kept_files`. An upgrade from an earlier version that had a key turns "Back up this phone" on.

## The two background runs

`Backlog.kt` starts the long run that also sends everything, with the app closed and the screen off. It runs `backlogMain` (`lib/background/backlog.dart`) in its own Flutter engine.

- Android 14 and later: a user initiated data transfer job. It has no 10 minute limit and shows a notification with a Stop button. Android only lets it be scheduled while the app is on screen.
- Android 10 to 13: a `dataSync` foreground service holding a wake lock and a Wi-Fi lock.

`lib/background/backlog_run.dart` is its loop: check the server, scan, hash, compare, send until nothing is left. A server that stops answering is waited for in 30 second steps (30 minutes at most) without using up any file's tries.

The periodic WorkManager task (`lib/background/upload_job.dart`) picks up new photos and videos about every 15 minutes, within Android's own scheduling.

## Uploading

A file up to 16 MB goes in one `POST /api/assets`. A larger one uses the resumable upload Immich added in v4 (`/api/uploads`): the file is created with its SHA-1 and length, then sent in 8 MB pieces. The upload's address is stored with the queue entry, so the next run asks the server how much it holds and sends only the rest. A server without that address (v3) gets the single request.

Immich answers the create call with an interim `104` before the `201`. `dart:io` takes the 104 for the answer, so that one request is written on a plain socket (`postSkippingInterim` in `lib/data/immich_http.dart`). The `201` is chunked with no length, so it is read to its last chunk and not to the end of the connection.

No upload has a limit on its total time. It is abandoned only when no bytes have moved for 60 seconds.

## The upload queue

`lib/core/upload_engine.dart` is a state machine over `pending`, `inFlight`, `retryWait`, `done` and `failed`.

1. A run first calls `bulk-upload-check` with the SHA-1 of every candidate. Files the server already holds are settled as `done` and nothing is sent.
2. Each accepted file is leased (`inFlight`), uploaded, and settled by the answer.
3. A network error, a timeout, a 5xx or a 429 sends the file to `retryWait` with a doubling delay (capped at one hour). Twelve attempts end in `failed`, and "Back up now" gives failed files another round.
4. A 401 or 403 stops the whole run and charges no file an attempt.
5. Any other 4xx fails that file for good.
6. After a kill, `recoverStale` puts `inFlight` entries back to `pending`. The checksum check settles any file that had in fact arrived.

## What "on your server" means

The app lists the server's assets, then asks `bulk-upload-check` about every device checksum the list did not show (archived, hidden or trashed items). The home screen says all files are safe only after that answer, and the "not on server" list names a reason for each file that is missing (`lib/core/backup_status.dart`).

## State on the phone

`lib/data/app_db.dart` keeps a SQLite file in WAL mode. Backup uses `local_assets`, `remote_assets`, `server_trash` and `uploads` (the queue). Each engine opens its own connection, and a busy timeout covers the moments both write. Another server address or key clears what was known about the old one.

## Server address and certificates

`lib/data/server_url.dart` takes what was typed. Plain HTTP is accepted only for home network and VPN addresses, and only after the person ticks a box saying so. A certificate Android does not trust is shown by its SHA-256 and used only after the person accepts it.

## Hashing

`lib/core/sha1.dart` hashes files in chunks and `hashFilesInIsolate` runs a batch of 24 files on a background isolate, so the UI isolate only receives the digests.

## The thumbnail cache

`lib/ui/thumbnail_cache.dart` holds thumbnail bytes in a byte budget (24 MB by default) with least recently used eviction. Queued requests that scrolled out of view are cancelled and the newest request loads first. `--dart-define=CACHE_MODE=naive` rebuilds the first implementation so the measured before and after builds come from one source tree.
