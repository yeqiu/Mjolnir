#!/bin/sh
set -eu
cd "$(dirname "$0")"
SDK=${ANDROID_SDK_ROOT:-${ANDROID_HOME:-$HOME/Library/Android/sdk}}
PLATFORM=${ANDROID_PLATFORM:-android-35}
BUILD_TOOLS=${ANDROID_BUILD_TOOLS:-35.0.0}
TEMP=$(mktemp -d)
trap 'rm -r "$TEMP"' EXIT
mkdir "$TEMP/classes"
javac --release 8 -cp "$SDK/platforms/$PLATFORM/android.jar" \
  -d "$TEMP/classes" AppPresentation.java
"$SDK/build-tools/$BUILD_TOOLS/d8" --min-api 23 \
  --lib "$SDK/platforms/$PLATFORM/android.jar" --output "$TEMP" \
  "$TEMP/classes/com/yeqiu/mjolnir/shell/AppPresentation.class"
cp "$TEMP/classes.dex" ../../assets/platform_tools/app_presentation.dex
