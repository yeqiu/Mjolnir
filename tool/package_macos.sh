#!/usr/bin/env bash
# Build and package the macOS artifact produced by the current Flutter checkout.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

version_line="$(grep -E '^version:[[:space:]]*[0-9]+\.[0-9]+\.[0-9]+\+[0-9]+[[:space:]]*$' pubspec.yaml)"
full_version="${version_line#* }"
full_version="${full_version// /}"
version="${full_version%%+*}"
mac_arch="${MJOLNIR_MAC_ARCH:-arm64}"
app="build/macos/Build/Products/Release/Mjolnir.app"
release="build/releases/v${full_version}"
name="Mjolnir-${version}-macos-${mac_arch}.dmg"

if [[ ! -d "$app" ]]; then
  echo "Missing $app; run flutter build macos --release first." >&2
  exit 1
fi
codesign --verify --deep --strict "$app"
mkdir -p "$release"

temp="$(mktemp -d "${TMPDIR:-/tmp}/mjolnir-macos-release.XXXXXX")"
cleanup() {
  if [[ -n "${mounted:-}" && -d "$mounted" ]]; then
    hdiutil detach "$mounted" -quiet || true
  fi
  rm -rf "$temp"
}
trap cleanup EXIT

stage="$temp/dmg"
mkdir -p "$stage"
ditto "$app" "$stage/Mjolnir.app"
ln -s /Applications "$stage/Applications"
dmg="$temp/$name"
hdiutil create -volname Mjolnir -srcfolder "$stage" -fs HFS+ -format UDZO "$dmg" >/dev/null
hdiutil verify "$dmg" >/dev/null
mounted="$temp/mounted"
mkdir -p "$mounted"
hdiutil attach "$dmg" -readonly -nobrowse -mountpoint "$mounted" >/dev/null
codesign --verify --deep --strict "$mounted/Mjolnir.app"
hdiutil detach "$mounted" -quiet
mounted=""
cp "$dmg" "$release/$name"
shasum -a 256 "$release/$name" | awk '{print $1 "  " $2}'
printf 'Created %s\n' "$release/$name"
