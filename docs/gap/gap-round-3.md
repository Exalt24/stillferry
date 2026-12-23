# Gap round 3, the 2.0 screens

One reviewer, on an Android 14 emulator with the release build and a local Immich v4.0.1 server with generated files.

Angles: device screens at font scale 2.0, offline and empty states, the new settings.

Seen: the Rules tab, a person's page, a period's page, Settings, the storage limit list, Kept, the album list and Rules tab in airplane mode, a kept album and a kept video offline, the "Stop keeping" question.

Found 1:

1. The storage limit list did not show which limit was in force. Fixed: the current choice carries a mark and is announced as selected, and a typed limit gets its own marked line. Test: `test/ui/cap_dialog_test.dart`, "the limit in force is the one marked".

Nothing was cut off or unreadable at font scale 2.0.
