# Review round 1 of 2.0 with three reviewers (2026-12-23, reviewed at a99c92e, fixed in eb7665f)

## Accessibility and settings (7)
1. The viewer showed "Keep this album" as the reason a video would not play.
2. The album page progress bar gave no reason for waiting.
3. "Wi-Fi only" did not say it covers backup too.
4. The video seek bar was under 48 dp and had no slider semantics.
5. The viewer had no share or open with.
6. Albums could not be searched by name.
7. The photo access row did not refresh on return to the app.

## Failures and data safety (5)
8. An unreachable server used up the 12 download attempts.
9. A full phone gave no reason.
10. One file too big for the phone blocked the smaller ones.
11. "Stop keeping" could say the server still had the photos when that was not known.
12. Changing the server address forgot the kept list without a warning.

## Screens, copy and demo (7)
13. The launcher icon was cropped.
14. Turning backup on uploaded the whole library without asking.
15. Tabs that cannot load showed while offline.
16. Sign out left cached data, and the privacy page did not match.
17. The HTTPS by default claim did not match the address handling.
18. A wrong icon path in the listing and stale screenshots.
19. The demo clip showed old screens.
