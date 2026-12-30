Stillferry 2.0 keeps chosen albums from your own Immich server on your phone and lets other apps attach any server photo. It is an unofficial companion to the Immich app.

- Keep albums, favourites, the last 1, 3, 6 or 12 months, or a person, with an optional storage limit.
- Open kept photos and videos inside the app without the server.
- Attach a photo from any album through Android's file picker.
- Backup of this phone is optional and off on a new install.

Needs Android 10 or later and an Immich server. This version was tested against Immich 4.0.1; on a version 3 server, large uploads start over after a drop. The API key needs album.read, asset.read, asset.view, asset.download and server.about, plus person.read to keep a person, asset.upload for backup and user.read to keep your list if the server address changes. Coming from 1.x, add the new permissions to your key.

If your server is on plain http, the key is sent only through a VPN or on a network you have called yours: after an upgrade, open the app once at home and tap This is my home network.

The APK was tested on Android emulators with generated files. It is signed with the project's upload key, which is not the key Google Play signs with, so a later Play install cannot update over it without uninstalling first.
