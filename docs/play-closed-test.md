# Google Play closed test

Notes on getting Stillferry onto Google Play as a closed test. Nothing here is a secret: the upload key and its password live outside the repository.

## What exists

- App in the Play Console: Stillferry: Photo Backup, package `dev.exalt24.stillferry`, free, created 2026-12-11.
- Build: version 1.0.0 (version code 1), signed app bundle from `flutter build appbundle --release` (see [release.md](release.md)).
- Track: Closed testing, Alpha, 178 countries and regions targeted.
- Testers: the Google Group `typeferry-testers@googlegroups.com`, shared with the Typeferry test. Feedback goes to the contact email on the listing.
- Privacy policy: https://exalt24.github.io/stillferry/privacy.html (GitHub Pages from `docs/privacy.html`; the data deletion link points at its `#deleting-your-data` section).

## Steps done

1. 2026-12-11: created the app, set the privacy policy address, ads (none), sign in instructions for the reviewer (the timeline works without a server; uploading needs the reviewer's own Immich server and key), content rating (Everyone, all questions answered No), target audience 18 and over, data safety (photos collected for app functionality, not shared, encrypted in transit, deletion link), advertising ID (not used), government, financial and health declarations (none).
2. 2026-12-12: store listing (name, short and full description, 512 icon, 1024x500 feature graphic from `brand/play/`, four phone screenshots taken from the release build on an emulator with generated sample photos), category Photography, contact email and website.
3. 2026-12-12: uploaded the app bundle to the Alpha track, release notes in plain words, and the photo permission declaration the upload asked for (the app reads the whole library for its timeline and background backup, which a picker cannot do).
4. 2026-12-12: sent all 15 changes in Publishing overview to Google. The Console showed "Changes in review" with quick checks running (up to 14 minutes), then review (usually within 7 days, can take longer).

## Version 2.0

Not uploaded. The listing text for it is in [play/listing.md](play/listing.md).

## Join the test

Testers first join the Google Group at https://groups.google.com/g/typeferry-testers, then open the opt-in link for this app. Play shows the link on the Testers tab once the release is live; it has the form `https://play.google.com/apps/testing/dev.exalt24.stillferry`.

## Still open

- Google's review of the 15 changes. When it clears, the release is live on the Alpha track.
- Production access needs at least 12 testers opted in for 14 days in a row.
- The Console asks every developer to declare trader status by February 2027. It does not block this test.
- The app has no privacy policy link inside the app itself. Play asks for one in the app as well as on the listing, so a review note about it is possible. Version 2.0 has a "Privacy policy" row in Settings.
