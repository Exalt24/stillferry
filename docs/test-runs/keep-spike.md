# Step 0: can an album be kept as ordinary files?

Run 2026-12-23 on an Android 14 emulator (Google APIs with Play, x86_64) against a local Immich v4.0.1 server, with generated files. The official Immich app 4.0.1 was installed beside a throwaway build that downloaded two albums into `Pictures/Stillferry/<album>/`: one of the signed-in user's (two photos with a capture date and GPS position, one video) and one shared by a second user (one photo).

## Download

| File | Server SHA-1 | SHA-1 of the file on the phone |
|---|---|---|
| beach_2024.jpg | 03fc5b1940f24f2945e377c90cb85075ce2e3595 | the same |
| garden_2023.jpg | d0383055d926fb42a3a808b079f5c4551cafa706 | the same |
| clip_2024.mp4 | 25bee5f9a30dc0ab13e50f5b94c4c6d11d7ea22b | the same |
| shared_gran.jpg | 3bee84ff744aaf434ccd49ac93892e5280299b1f | the same |

- `datetaken` in the media library was the capture date of each file (2024-03-14, 2023-07-02, 2024-05-20, 2022-12-25), and `beach_2024.jpg` pulled from the phone still held its GPS position.
- Writing them needed no permission.
- The original download honours `Range` (206). A range that starts at or past the end is answered 404, so a finished part is never asked for again.

## Photo Picker

The system Photo Picker listed all four under their capture dates. Its Albums tab does not list the folders: it showed only its own fixed groups.

## Beside the official Immich app

- With both folders chosen for backup, the official app counted the three own files as already backed up and uploaded nothing for them. Each photo appeared once in its timeline.
- The shared album's photo was not in the user's own library, so choosing that folder for backup uploaded a copy of it (server count 3 to 4). The app warns about this on a shared album.

## Free Up Space in the official app

- With the two folders chosen for backup, it offered all four kept files (304.3 KiB). After the person allowed Android's dialog they were moved to the phone's trash, where a normal query no longer lists them.
- With both folders under its "Keep on device", the same scan found 0.

So Stillferry notices a kept file that is gone, says so and waits to be asked before downloading it again, and tells the person to add the folders to that list.

## Verdict

Go. No duplicate on screen or server for the user's own albums, and the files appear in the picker.
