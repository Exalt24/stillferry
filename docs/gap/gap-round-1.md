# Gap round 1

One reviewer (the person who did the work), not three independent agents. Read: every screen on an Android 14 emulator in light, dark, large font (1.8) and landscape, the screen code, and the help text.

Found and fixed:

1. The help page said new photos "are sent about every 15 minutes". Android decides when the job runs, so it now says the app looks about every 15 minutes and Android can make it wait longer.
2. The "Show details" button on the help page did not tell a screen reader whether the details are open. It now carries `aria-expanded`.
3. The certificate fingerprint wrapped in the middle of a byte, which makes it hard to compare with the server's. It now shows eight pairs to a line.

Defects found by running the app are listed in the README under "What broke".

Looked at and left as they are:

- Tapping a tile does not open the photo. Viewing is the Immich app's job; this app says what is backed up.
- Changing only the server address needs the key typed again. The key is never shown back.
