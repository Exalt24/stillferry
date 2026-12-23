# Keeping albums on the emulator

Version 2.0 on an Android 14 emulator against a local Immich v4.0.1 server, 2026-12-23, with generated files. The key had only `server.about`, `album.read`, `asset.read`, `asset.view` and `asset.download` unless a line says otherwise, and the app had no photo permission. `tools/keep_e2e.py` seeds albums and compares SHA-1 checksums. These runs were on debug builds except the last section.

## Keeping

| Run | Result |
|---|---|
| Album of 500 photos and 3 videos (95 MB), process killed with `kill -9` when the folder held 100 files, app not reopened | Android started the job again in a new process; 503 of 503 match ([keep-verify.json](keep-verify.json)) |
| 90 MB video, airplane mode at 33.8 MB, then network back | Stayed at 33,829,216 bytes while offline, continued from there |
| Same download, emulator rebooted at 55 MB, app not opened | Continued from 56.8 MB and finished; checksum matches ([keep-resume-video.json](keep-resume-video.json)) |
| 280 MB video, Stop on the notification | Part file stopped at 79 MB, the app showed "Downloads stopped"; Resume continued from there and the checksum matched |
| 280 MB video with 762 MB free | Refused before starting: "Needs 769 MB, only 762 MB is free." |

## Staying current

| Run | Result |
|---|---|
| 3 items added and 5 removed on the server, Check now | 501 of 501 match, nothing extra |
| 30 items removed | Nothing deleted until "Remove from phone" was pressed; then 471 of 471 match |
| One kept file edited and one deleted on the phone | The deleted one showed "1 item removed from this phone" and was not fetched again by itself |
| Both then removed from the album on the server | The edited file stayed on the phone |
| Server container stopped, Check now | Nothing removed, "Server not reachable" |
| Key deleted on the server, Check now | Nothing removed, "The server refused your key"; entering a new key kept the albums |
| Album deleted on the server | Files stayed, "No longer on your server" |

## Settings and removing

- Stop keeping the 503 file album: the dialog said 95 MB would be freed; all 503 files went in about 10 seconds and free space rose by about 94 MB.
- Only while charging, battery unplugged: "Download again" downloaded nothing and showed "Waiting for the charger". It downloaded after the power came back.

## Backup and upgrade

- On a new install backup was off. Turning it on with the key above said "This key is missing asset.upload".
- With a full key and "Only from a date" set to 1 December, 1 of 6 camera photos was uploaded, the card said 5 older files were left out, and nothing from the kept folders was listed for backup.
- Upgrade: the build of the previous commit (1.1.0) was connected with a key holding only 1.1's four permissions and backed up 6 photos. 2.0.0 installed over it opened on Albums, which named `album.read` and `asset.download` as missing; backup was still on and uploaded a new photo with the old key.

## Release build

A fresh install of the release APK connected, kept a three item album in the background and reported 3 of 3; Stop keeping then removed the files and the album's folder. Screens at font scale 1.0 and 2.0 are in [../screenshots/2.0/](../screenshots/2.0/).

## Not covered

No real phone, so battery, heat, a manufacturer's background limits and vendor galleries are untested. Android 10 to 13 use the foreground service instead of the data transfer job, and keeping was not run there. HEIC, RAW and motion photos were not tried.
