# Review round 4 of 2.0 with three reviewers (2026-12-24, reviewed the change bc17070..35372f9, fixed in b6cda1c)

FINDINGS: 3 distinct. The number in brackets is likelihood times impact.

1. [3] The removal question for a date rule said the photos had only grown older without checking it, so a bulk deletion on the server read as harmless. It now says so only when every held item is older than the rule covers.
2. [4] The backup card said "Waiting for Wi-Fi" for files it would never send (deleted or in the trash on the server). Reported by two reviewers.
3. [1] "Check now" could announce an old result while a reload was already running.

Also fixed, noted by a reviewer as a narrow timing risk: a settle running beside "Keep the files" could write a dropped row back.
