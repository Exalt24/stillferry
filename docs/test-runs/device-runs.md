# Device runs of version 1.1, 2026-12-23

Android emulators on one PC, release builds, Immich v4.0.1 on the same PC, generated files. Server counts were read from Immich's own API. Checksums were compared by `tools/e2e.py verify`. Times are the PC's clock, read every 30 seconds.

## 600 photos with the app left, screen off, battery unplugged, deep doze forced

Upload capped by a TCP proxy on the PC at 200 KB/s.

| Run | Android | Long run | Photo set | On the server when the app was left | 600 reached | Doze state while waiting | Checksums at the end |
|---|---|---|---|---|---|---|---|
| 1 | 14 | user initiated data transfer job | 118.7 MB | 13 at 14:08:07 | between 14:20:07 and 14:20:37 | IDLE | 600 assets, 600 distinct, all match |
| 2 | 14 | user initiated data transfer job | 184.5 MB | 52 at 14:26:22 | between 14:44:12 and 14:44:42 | IDLE | 600 assets, 600 distinct, all match |
| 3 | 13 | foreground service | 184.5 MB | 0 at 15:17:02 | between 15:35:51 and 15:36:21 | IDLE | 600 assets, 600 distinct, all match |

The finished notification read "600 files sent to your server." in runs 1 and 2 and "600 files are now on your server." in run 3 (the text changed between them).

## A large video, a cut, a crash and a force stop

13 photos, a 5 MB video and a 68,337,859 byte video, 75,527,024 bytes together. Upload capped at 400 KB/s. Bytes are what the proxy passed from the phone to the server, headers included.

| Run | What was done | Result | Bytes sent |
|---|---|---|---|
| Cut | Every connection dropped at 30% of the large video | The run carried on by itself, 15 assets, all files match | 75,561,237 |
| Crash and force stop | `am crash` at 30%, `am force-stop` at 60% | After the crash Android restarted the service about 1 s later and the upload carried on. After the force stop nothing ran until the app was opened; "Back up now" carried on at 62%. 15 assets, all match, no name twice | 75,602,470 |

## Location and duplicates

Three JPEGs with a GPS position among 13 files.

- Version 1.0 uploaded them without the position (the server showed none, and the bytes differed from the files).
- Version 1.1 uploaded them byte for byte, position included.
- Upgrading from 1.0 keeps the old copies: the server then held 16 assets for 13 files.
- Official Immich app 4.0.1 first, then Stillferry 1.1: 13 assets, none added. Stillferry first, then the official app: 13 assets, none added.

## Other checks on Android 14

- Server over https with a self signed certificate: the fingerprint shown matched the certificate, and all 15 files went up, the large video in pieces.
- A second API key deleted while connected: "The server refused your key", and entering the good key recovered.
- Airplane mode: "Server not reachable", and "Check again" recovered.
- A photo added with the app closed (emulator on power, not dozing) was on the server 14 to 15 minutes after connecting, sent by the periodic job.
- After the merge, on the build from main: the help page and its details showed the current wording, and "Privacy policy" in Settings opened the published page in Chrome.
