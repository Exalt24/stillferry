# Stillferry brand

Name: Stillferry. Backups: Stillcrossing, Photoferry.

Previous names: none.

Kept on purpose: none.

Tagline: Keeps the Immich albums you choose on your Android phone, where every app can use them.

Store line: Stillferry: offline albums for Immich. Say "unofficial" wherever Immich is named.

The tagline describes version 2.0.

## Why the name stays

A still is a photograph and a ferry carries things across and back. Version 1 carried stills to the server; version 2 brings the chosen ones back. The meaning holds in both directions, and the package id `dev.exalt24.stillferry` is already in the Play Console.

## Mark

A photo, with its sun and hills cut out, riding on a boat hull. Drawn from plain geometry on a 64 by 64 grid in one colour, solid shapes so that it holds at small sizes. The master is `brand/stillferry-mark.svg`; `brand/icons/` is exported from it with `brand_icon_kit.cjs --bg "#1F4E79" --fg "#FFFFFF" --name Stillferry`, and the kit's check passes (2026-12-23). Read by eye at 16, 48 and 512 px on the background colour.

The photo glyph alone is generic; the hull is what tells it apart, so never use one without the other. The minimum size is 16 px. The favicons are white on transparent and need a dark surface.

The app's launcher resources under `android/` are copies of `brand/icons/android/res/` (copied 2026-12-23). The adaptive icon insets the foreground and monochrome layers by 17.3% so the art stays inside the 66dp circle a launcher shows: keep that inset if the kit is run again.

`brand/play/feature-1024x500.png` shows the current mark and the 2.0 tagline, redrawn 2026-12-23. Upload it only with the 2.0 listing.

## Colours

| Role | Value | Contrast |
|---|---|---|
| Background | #1F4E79 | |
| Mark and text on it | #FFFFFF | 8.66 to 1 on the background, computed with brand_contrast.py |

## Fonts

The app uses the Material default on Android, Roboto (Apache 2.0). No font file is shipped. The wordmark appears only in the social preview and Open Graph images, set in the system sans font.

## Collision evidence (2026-12-23)

`brand_name_check.py`: .com registered; .io, .app and .dev not registered; no GitHub user or organisation and no well known repository of this name; no npm, PyPI or crates package; no Apple App Store hit; no Google Play app with the id `dev.exalt24.stillferry` visible publicly. A web search for the name found no app, company or trademark called Stillferry.

The trademark registers (USPTO, WIPO, IPOPHL, EUIPO) have **not** been searched; TMview timed out here. This is not a clearance and the name is a working name. Search them in classes 9 and 42 before money is spent on the name. The backups were not rechecked.

## Owed before anything is public

A comparison of the icon with other Immich apps at list size, and an independent review of the icon and listing text.
