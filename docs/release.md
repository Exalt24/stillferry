# Release signing

The release build type signs with an upload key when `android/key.properties` exists, and falls back to the debug key when it does not, so a fresh clone still builds and installs on an emulator.

1. Make the key once and keep it outside the repository: `keytool -genkeypair -v -keystore stillferry_upload.jks -storetype PKCS12 -alias upload -keyalg RSA -keysize 2048 -validity 10000`.
2. Create `android/key.properties` (already git ignored) with `storePassword`, `keyPassword`, `keyAlias=upload` and `storeFile` with forward slashes.
3. `flutter build appbundle --release` writes `build/app/outputs/bundle/release/app-release.aab`.
4. Check the signer with `keytool -printcert -jarfile build/app/outputs/bundle/release/app-release.aab` against `keytool -list -v -keystore <the keystore>`; the SHA-256 fingerprints must match. The saved run is [test-runs/release-bundle.txt](test-runs/release-bundle.txt).

Raise `version` in `pubspec.yaml` for every upload (the number after the plus sign is the Android version code). Version 1.0.0 was uploaded to a Play closed test ([play-closed-test.md](play-closed-test.md)). Versions 1.1.0 and 2.0.0 have not been uploaded to Play. A 2.0.0 APK was built with the same upload key and checked with `apksigner verify --print-certs`; it is not published. The text for a GitHub release is staged in [release-notes-2.0.0.md](release-notes-2.0.0.md).
