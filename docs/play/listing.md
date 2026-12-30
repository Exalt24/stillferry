# Play listing for version 2.0

Entered in the Console and sent for review on 2026-12-30.

## App name

At most 30 characters.

```
Stillferry: Immich Albums
```

## Short description

At most 80 characters.

```
Keep your Immich albums on your phone and open them with or without the server.
```

## Full description

At most 4000 characters.

```
Stillferry is an unofficial companion app for Immich. It keeps the albums you choose from your own server on your phone, as ordinary photo and video files.

KEEP
- Switch on an album, yours or one shared with you, and its photos and videos are saved on the phone.
- Or keep your favourites, the last 1, 3, 6 or 12 months, or a named person.
- See what it will take before it starts. Set a storage limit and the newest items that fit are kept.
- Wi-Fi only and only while charging are there when you want them.
- Kept albums follow the server. A large removal asks you first.

OPEN
- Other apps can use the saved files with no connection.
- Kept albums open inside Stillferry in airplane mode, photos and videos.

ATTACH
- In another app's file picker, choose Stillferry to attach a photo from any of your albums, kept or not.

BACK UP
- Optional, off until you turn it on: send this phone's photos and videos to your server. You choose new ones only, which is the default, or everything.

YOUR SERVER
- There is no Stillferry account and no Stillferry server. The app talks to the address you give it, with an API key you make in Immich.
- Stillferry never deletes anything on your server.

You need your own Immich server, version 4.

Stillferry is not made by or affiliated with the Immich project.
```

## Release notes

At most 500 characters.

```
Version 2.0 keeps chosen albums, favourites, recent months or a person on your phone, opens them without the server, and lets other apps attach server photos from the file picker. There is a storage limit, and backup of this phone is now optional and off on a new install. From 1.x, add album.read and asset.download to your API key. Server on plain http: open the app once at home and tap This is my home network.
```

## Graphics

- Icon 512 by 512: `brand/icons/play-store-icon.png`.
- Feature graphic 1024 by 500: `brand/play/feature-1024x500.png`.
- Phone screenshots, 1080 by 2160, from the release build on an emulator with generated files: `docs/play/screenshots/`.

## The 1.0 listing it replaced

Name "Stillferry: Photo Backup". Short description "Back up phone photos to your own Immich server and browse them by day". Screenshots `settings0.png`, `scrub.png`, `final.png` and `timeline-top.png`, still in the Console's asset library. Full description:

```
Stillferry is an unofficial Android app for people who run their own Immich server. It shows the photos on your phone as a timeline grouped by day and backs them up to your server in the background.

What it does
• Shows your photo library as a day by day grid with sticky date headers and a scrubber you can drag to jump to a month.
• Marks each photo as only on the phone or already on the server, so you can see what is still waiting.
• Uploads photos to your Immich server over your own connection, using an API key you create in your Immich account settings.
• Keeps going in the background and picks up where it stopped if the app is closed or the phone restarts. The server checks each photo by its checksum, so the same photo is not stored twice.
• You can limit uploads to Wi-Fi networks that are not metered, or pause them.

What you need
An Immich server of your own that the phone can reach, and an API key from Account Settings in Immich. The timeline works without a server.

Your photos and privacy
Photos go only to the server address you enter. There are no accounts, no ads and no analytics, and nothing is sent to the developer. The server address and key stay in the app's private storage on your phone. The app only reads your photos. It never changes or deletes them.

Stillferry is not made by or affiliated with the Immich project. The source code is public at github.com/Exalt24/stillferry.
```
