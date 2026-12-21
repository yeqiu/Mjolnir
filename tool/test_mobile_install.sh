#!/usr/bin/env bash
# Generate a permissionless, no-code test APK and exercise the macOS install
# button without installing or removing the real Mjolnir Android app.
set -euo pipefail
: "${MJOLNIR_TEST_SERIAL:?Set the authorized USB serial explicitly}"
: "${ANDROID_HOME:=${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
: "${BUILD_TOOLS:=$ANDROID_HOME/build-tools/35.0.0}"
: "${ANDROID_JAR:=$ANDROID_HOME/platforms/android-35/android.jar}"
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
cat > "$work/AndroidManifest.xml" <<'MANIFEST'
<manifest xmlns:android="http://schemas.android.com/apk/res/android"
    package="com.yeqiu.mjolnir.installprobe" android:versionCode="1" android:versionName="1">
    <uses-sdk android:minSdkVersion="30" android:targetSdkVersion="35" />
    <application android:label="Mjolnir Install Probe" android:hasCode="false" />
</manifest>
MANIFEST
"$BUILD_TOOLS/aapt2" link -o "$work/unsigned.apk" -I "$ANDROID_JAR" --manifest "$work/AndroidManifest.xml"
"$BUILD_TOOLS/zipalign" -f 4 "$work/unsigned.apk" "$work/aligned.apk"
keytool -genkeypair -keystore "$work/fixture.jks" -storepass fixture -keypass fixture \
  -alias fixture -keyalg RSA -keysize 2048 -validity 7 -dname 'CN=Local install test'
"$BUILD_TOOLS/apksigner" sign --ks "$work/fixture.jks" --ks-pass pass:fixture \
  --out "$work/probe.apk" "$work/aligned.apk"
MJOLNIR_TEST_INSTALL_APK="$work/probe.apk" MJOLNIR_TEST_AAPT2="$BUILD_TOOLS/aapt2" \
  flutter test --no-pub -d macos integration_test/mobile_install_test.dart "$@"
