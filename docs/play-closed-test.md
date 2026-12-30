# Google Play closed test

Notes on getting Stillferry onto Google Play as a closed test. Nothing here is a secret: the upload key, its password and the reviewer's key live outside the repository.

## What exists

- App in the Play Console: Stillferry: Immich Albums (was Stillferry: Photo Backup), package `dev.exalt24.stillferry`, free, created 2026-12-11.
- Build: version 2.0.0 (version code 3), signed app bundle from `flutter build appbundle --release` (see [release.md](release.md)). It replaces 1.0.0 (version code 1).
- Track: Closed testing, Alpha, 178 countries and regions targeted.
- Testers: the Google Group `typeferry-testers@googlegroups.com`, shared with the Typeferry test. Feedback goes to the contact email on the listing.
- Privacy policy: https://exalt24.github.io/stillferry/privacy.html (GitHub Pages from `docs/privacy.html`; the data deletion link points at its `#deleting-your-data` section).

## Steps done

1. 2026-12-11: created the app, set the privacy policy address, ads (none), sign in instructions, content rating (Everyone, all questions answered No), target audience 18 and over, data safety, advertising ID (not used), government, financial and health declarations (none).
2. 2026-12-12: store listing for 1.0, category Photography, contact email and website, bundle 1.0.0 on the Alpha track, photo permission declaration. All 15 changes were sent to Google and published.
3. 2026-12-30: 2.0.0 and the changes below, sent for review as 7 changes.

## Changed for 2.0 (2026-12-30)

| Item | Before | Now |
|---|---|---|
| Data safety, encrypted in transit | Yes | No: the app can send over plain HTTP on a home network or VPN |
| Data safety, photos and videos | Photos | Photos and videos (collected, not shared, optional, app functionality) |
| Sign in details | No username or password; said the timeline works without a server and to write by email for a test server | Server address as the username, key as the password, and the steps below |
| Foreground service declaration | none | Data sync, "Backing up, restoring", with [the clip](play/fgs-data-sync.mp4) |
| Photo and video permissions | one reason for `READ_MEDIA_IMAGES` (library timeline and backup) | reasons for images and videos, both about "Back up this phone" |
| Store listing | 1.0 name, text, screenshots and feature graphic | [play/listing.md](play/listing.md) |

Reviewer instructions on the Console:

```
The app connects to a photo server. Use our review server:
1. Server address: the username given here.
2. API key: the password given here.
3. Tap Connect.
4. In Albums search 2018, open "2018'08 - August's Pictures", switch on "Keep on this phone". The Kept tab shows the files.
5. Backup: Settings, "Back up this phone", switch it on, pick Everything, Turn on, Allow all.
The server forwards to Immich's public demo and discards uploads. If it does not answer, retry in 5 minutes.
```

These steps were run as written on an Android 14 emulator: 12 of 12 kept files arrived and 4 photos and videos were reported as on the server.

## Reviewer server

2.0 opens nothing without a server, and Immich's public demo cannot be used directly: it resets every few hours, which removes any API key made on it. `server/review/` is a small Cloudflare Pages worker (free plan) at `https://stillferry-review.pages.dev` that takes one fixed key, signs in to the demo itself and forwards the read requests the app makes. Uploads are read and thrown away; only their checksums are kept, for 30 days in a D1 database, so the app sees what it sent. Nothing on the demo can be changed through it.

```bash
cd server/review
npm test
npm run schema    # once, creates the D1 table
npm run deploy    # the secret REVIEW_KEY and the D1 binding DB are set on the Pages project
```

It depends on demo.immich.app staying public with its published login. If a review fails to connect, check that first.

## Join the test

Testers first join the Google Group at https://groups.google.com/g/typeferry-testers, then open the opt-in link for this app. Play shows the link on the Testers tab once the release is live; it has the form `https://play.google.com/apps/testing/dev.exalt24.stillferry`.

## Still open

- Google's review of the 7 changes of 2026-12-30.
- Production access needs at least 12 testers opted in for 14 days in a row.
- The app-level trader status confirmation. The developer account is declared as a trader and the app inherits that until it is confirmed; the Console's warning was dismissed to send the release.
