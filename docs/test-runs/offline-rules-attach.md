# Offline browsing, rules, the storage limit and the file picker

Run on 2026-12-23 against a local Immich v4.0.1 server with generated files (`tools/keep_e2e.py`), on Android emulators with release builds. Albums: Trip (24 photos and 2 videos, 2.7 MB), Family (8 photos), Recent (6 photos taken in the last weeks). Three Trip items were marked as favourites and four carried the face of a person named Lola.

## Rules match the server search

Android 14. Each rule was kept in the app, then every file on the phone was hashed and compared with the same search on the server (`keep_e2e.py verify <name> --rule <rule>`).

| Kept | Server search | Items | Result |
|---|---|---|---|
| Trip (album) | album | 26 | all SHA-1 match, nothing missing or extra |
| Favourites | isFavorite | 3 | all present |
| Last 3 months | takenAfter | 6 | all present, nothing extra |
| Lola | personIds | 4 | all present |

Favourites and Lola ask for files that are also in Trip. Each is saved once, in Trip's folder: 32 files on the phone for 39 asked for. The Kept screen says so on both cards.

## Storage limit

Limit typed as 1 MB (1,000,000 bytes). The app asked first: "14 items, 1.9 MB, leave this phone. They stay on your server." Afterwards the phone held 18 files, 991,308 bytes, which is exactly the set a newest first fill of the limit gives when computed from the server's dates and sizes. A newer 1.5 MB video that could not fit was left out while older small photos stayed. Setting No limit brought all 32 files back with matching SHA-1.

## Offline

Airplane mode, app force stopped, cold start: the first frame took 612 ms and 486 ms in two runs. The Albums screen listed the four kept sets under "On this phone". The grid was complete in a screenshot taken 2 s after tapping Trip, the full photo in one taken 2 s after tapping it, and a kept video played to its end.

## Attaching from another app

Chrome's file box on a page served by the development machine, which reports the name, size and SHA-1 of what it receives.

| Case | File | Result |
|---|---|---|
| Server up, album not kept (Family) | Family_0001.jpg | 26,465 bytes, SHA-1 equal to the server's |
| Server stopped, kept album (Trip) | Trip_0001.jpg | 26,084 bytes, SHA-1 equal to the file on the phone and the server's |

With the server stopped the picker lists the kept albums, shows their pictures and says "Your server is not reachable".

`DocumentsProviderTest` (`./gradlew connectedDebugAndroidTest`, 4 tests, all passed on Android 14) checks the listing, the exact bytes and size, the thumbnail, that nothing the picker is told holds the key, that the root is gone when attaching is off or nobody is signed in, that a self signed certificate is refused until its fingerprint is the accepted one, and that only holders of `MANAGE_DOCUMENTS` may browse.

## Wi-Fi only

This run was missing from step 4. Wi-Fi only is on by default. With the emulator's Wi-Fi off, so that only mobile data was up, keeping an album left 0 files on the phone and the Kept screen said "Waiting for Wi-Fi." Turning Wi-Fi on downloaded everything with matching SHA-1.

| Android | Album | While on mobile data | After Wi-Fi |
|---|---|---|---|
| 14 | Family | 0 of 8 | 8 of 8 |
| 13 | Trip | 0 of 26 | 26 of 26 |
| 10 | Family | 0 of 8 | 8 of 8 |

Up to 1.1 the Android 10 to 13 foreground service ignored this setting; the engine now asks whether the network is metered before every file.

## Android 10 and 13

Keeping ran on an Android 13 (API 33) and an Android 10 (API 29) image, with all SHA-1 matching. Android 10 failed at first in three ways, all fixed and run again:

- a written file could not be read back by its path, so nothing was ever marked as done (read through the media library instead);
- the media library takes no video under Pictures, so videos go to `Movies/Stillferry/<folder>` there;
- its SQLite (3.22) rejects the upsert the photo scan used, so backup never ran (now an insert and an update).

After the fixes, backup on Android 10 also uploaded a camera file and the server held the same SHA-1. Installing again on Android 10 and keeping the same album saved second copies with " (1)" in the name, since a new install cannot see the old one's files.
