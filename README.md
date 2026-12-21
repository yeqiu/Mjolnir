# Mjolnir

Flutter-based Android device manager for macOS, with an optional Android companion app. Android 11+.

- Product requirements: [docs/需求记录.md](docs/需求记录.md)
- Open-source project review: [docs/参考项目与技术方案.md](docs/参考项目与技术方案.md)
- Test report: [docs/测试报告.md](docs/测试报告.md)

## Features

- Embedded ADB, QR/code pairing and USB-to-wireless. Previously saved devices are discovered passively; reconnect from History or explicitly forget them there. Disconnecting preserves history.
- Duplicate USB/wireless ADB connections merged into one device card; offline/stale transports are filtered with a 5-second presence check and stale forwards are cleaned up
- Device detail page with ordered quick actions: screenshot, screen recording, clear data & restart, current Activity, uninstall app, export APK (including split APK ZIP packaging), and drag-and-drop APK installation with friendly failure reasons
- Click the circular phone icon in device details for Android system info. Right-click to set a device nickname or pick a custom icon, or drop an image onto the icon to open the same circular crop dialog. Custom icons stay on this Mac and appear on the device and history cards.
- In-app ADB file manager: browse, upload, download, create folder, rename, delete and multi-select batch copy/delete
- In-app media gallery using standard Android MediaStore: newest-first ordering, All / Images / Videos filters, right-click copy to the macOS clipboard, double-click macOS Quick Look preview, and multi-select copy to `fromAndroid`
- Local workspace under `~/Downloads/mjolnir/` with `fromAndroid`, `cache/media`, `cache/screenshots` and `cache/recordings`
- scrcpy download resume, checksum verification, start/stop, and one-time foreground activation on macOS
- Device battery/storage/network details, dark/light theme
- Android companion automatically detects the connected desktop, shows USB/Wi-Fi status, and supports multi-select/drag-select photo and video transfers over ADB to `fromAndroid`, with progress and completion notifications.

## Install from GitHub Releases

Download the prebuilt release assets when published; Flutter and Xcode are not required on the end user's computer.

- **macOS 15 or newer:** Download `Mjolnir-<version>-macos-universal.dmg` (Apple silicon and Intel), open it and drag `Mjolnir.app` to Applications. The initial DMG builds are ad hoc signed, not signed with an Apple Developer ID or notarized. On a downloaded build, macOS may present a Gatekeeper warning. If you have verified the source and trust the app, follow Apple's [instructions for opening an app from an unidentified developer](https://support.apple.com/en-us/102445). Do not disable Gatekeeper.
- **Android 11 or newer:** Download `Mjolnir-<version>-android.apk` or use the desktop installer. For the desktop button, place that file at `~/Downloads/mjolnir/mobile/mjolnir.apk` (create the directory if needed).
- Compare the downloaded assets with `SHA256SUMS.txt` using `shasum -a 256 -c SHA256SUMS.txt` from their download directory.

## Development

```sh
flutter pub get
flutter analyze
flutter test
flutter run -d macos
```

Android application ID and macOS bundle ID: `com.yeqiu.mjolnir`.

## Package a GitHub release

On the maintainer's Mac, with the original Android signing files available:

```sh
flutter build apk --release
flutter build macos --release
python3 tool/package_release.py
```

The packaging script requires Python 3.11+ and the Android SDK build-tools. It checks that the app and APK versions match `pubspec.yaml`, verifies their signatures, checks the universal macOS binaries, creates and verifies the DMG, and writes SHA-256 checksums. Upload only the DMG, APK and `SHA256SUMS.txt` from `build/releases/v<version>+<build>/` as GitHub Release assets. Never upload the signing keystore or its password properties, even to a private repository. For a public source repository, contributors can build debug versions or configure their own release keys; do not share the maintainer's key.

For distribution without the Gatekeeper approval prompt on other Macs, use an Apple Developer ID Application certificate and notarize the app with Apple. This requires Apple Developer Program membership; the current ad hoc signing does not.

## Android release APK

The release build uses `android/signing/mjolnir-release.keystore` (PKCS#12) and the local `android/key.properties`, not the debug certificate. Keep both files backed up securely and out of version control. Restore the original key for every release that should update an existing installation; an APK signed with a different key cannot replace it in place.

```sh
flutter build apk --release
apksigner verify --verbose --print-certs build/app/outputs/flutter-apk/app-release.apk
```

`apksigner` is in the Android SDK's `build-tools` directory.

For one-click Android companion installation, place the real APK at `~/Downloads/mjolnir/mobile/mjolnir.apk`. To exercise the desktop button with a disposable APK instead (macOS debug test, only the specified phone):

```sh
MJOLNIR_TEST_SERIAL=<authorized-usb-serial> tool/test_mobile_install.sh
```

The test generates and removes its own separate package; it does not replace or uninstall Mjolnir. Set `ANDROID_HOME`, `BUILD_TOOLS` or `ANDROID_JAR` if your SDK differs from the script defaults.

Device integration tests read `MJOLNIR_TEST_SERIAL` and `MJOLNIR_TEST_ADB`; see `docs/测试报告.md`.

The macOS and Android launcher icons share [one PNG master](assets/branding/mjolnir.png). After editing it, use a Python environment with Pillow installed to regenerate the icon sizes and Android adaptive layers:

```sh
python3 -m pip install 'Pillow>=12.1'
python3 tool/generate_app_icons.py
```
