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

### Change in the Console

- **Data safety, "Is your data encrypted in transit?": No.** The answer given on 2026-12-11 was Yes, but the app sends over plain HTTP to a home network or VPN address when the person allows it. This is true of 1.0 as well, so it is worth correcting before 2.0 goes up.
- **App access (sign in details).** The note from 2026-12-11 says the timeline works without a server. In 2.0 the first screen is Connect and nothing else opens without a server, so the reviewer needs one. Replace it with the text below, filled in with a test server that answers over HTTPS from anywhere and holds only sample photos. The address and key go in the Console form only, never in this repository.

```
Stillferry is a companion app for a self hosted Immich photo server. It has no account of its own.
1. Open the app. The first screen asks for a server.
2. Server address: <https address of the test server>
3. API key: <key of the test account>
4. Press Connect. The Albums tab lists the sample albums.
5. Open an album and switch on "Keep on this phone". Its files are downloaded to the phone.
6. Optional, in Settings: "Back up this phone" sends this device's photos to the test server.
```

## Join the test

Testers first join the Google Group at https://groups.google.com/g/typeferry-testers, then open the opt-in link for this app. Play shows the link on the Testers tab once the release is live; it has the form `https://play.google.com/apps/testing/dev.exalt24.stillferry`.

## Still open

- Google's review of the 15 changes. When it clears, the release is live on the Alpha track.
- Production access needs at least 12 testers opted in for 14 days in a row.
- The Console asks every developer to declare trader status by February 2027. It does not block this test.
- Version 1.0 has no privacy policy link inside the app, and Play asks for one in the app as well as on the listing. Version 2.0 links it on the first screen and in Settings.
- A test server for the reviewer, reachable over HTTPS, before 2.0 is sent for review.
