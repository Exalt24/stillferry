# Play listing for version 2.0

Staged text. Nothing here has been uploaded.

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

## Before uploading 2.0

- The app name on the Console is "Stillferry: Photo Backup". Change it to the name above, since backup is no longer the main job.
- Data safety: photos still leave the phone only for backup, which is now off by default. Answer "encrypted in transit" with No while plain HTTP is allowed.
- Review the photo permission declaration from 1.0. Keeping albums needs no photo permission; backup of this phone still reads the library.
- Replace the reviewer's sign in instructions with the text in [../play-closed-test.md](../play-closed-test.md): without a server and a key the app cannot be tried.
