#!/usr/bin/env python3
"""Package existing, matching Flutter release builds for GitHub Releases on macOS."""

import hashlib
import os
import plistlib
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "build/macos/Build/Products/Release/Mjolnir.app"
APK = ROOT / "build/app/outputs/flutter-apk/app-release.apk"


def run(*args):
    subprocess.run(args, check=True)


def output(*args):
    return subprocess.check_output(args, text=True)


def android_tools():
    sdk = Path(os.environ.get("ANDROID_HOME") or os.environ.get("ANDROID_SDK_ROOT")
               or Path.home() / "Library/Android/sdk")
    candidates = [path for path in (sdk / "build-tools").glob("*")
                  if re.fullmatch(r"\d+(?:\.\d+)*", path.name)
                  and (path / "apksigner").is_file() and (path / "aapt").is_file()]
    if not candidates:
        raise RuntimeError(f"Android build-tools not found under {sdk}")
    return max(candidates, key=lambda path: tuple(map(int, path.name.split("."))))


def verify(version, build):
    if not APP.is_dir() or not APK.is_file():
        raise RuntimeError("Run flutter build macos --release and flutter build apk --release first.")
    with (APP / "Contents/Info.plist").open("rb") as stream:
        info = plistlib.load(stream)
    if (info["CFBundleIdentifier"], info["CFBundleShortVersionString"], info["CFBundleVersion"]) != (
        "com.yeqiu.mjolnir", version, build
    ):
        raise RuntimeError("macOS bundle ID or version does not match pubspec.yaml")
    run("codesign", "--verify", "--deep", "--strict", APP)
    # Flutter's release build includes both architectures; check the app and
    # every Mach-O binary (including native plugins and bundled ADB).
    for path in APP.rglob("*"):
        if not path.is_file() or path.is_symlink():
            continue
        result = subprocess.run(["lipo", "-archs", path], capture_output=True, text=True)
        if result.returncode == 0 and set(result.stdout.split()) != {"arm64", "x86_64"}:
            raise RuntimeError(f"Expected a universal Mach-O: {path}")
    tools = android_tools()
    badging = output(tools / "aapt", "dump", "badging", APK)
    package = re.search(r"^package: name='([^']+)' versionCode='([^']+)' versionName='([^']+)'", badging)
    if not package or package.groups() != ("com.yeqiu.mjolnir", build, version):
        raise RuntimeError("Android package ID or version does not match pubspec.yaml")
    run(tools / "apksigner", "verify", APK)


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        while chunk := stream.read(1024 * 1024):
            digest.update(chunk)
    return digest.hexdigest()


def main():
    match = re.search(r"^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$", (ROOT / "pubspec.yaml").read_text(), re.M)
    if not match:
        raise RuntimeError("Expected a version such as 1.0.0+1 in pubspec.yaml")
    version, build = match.groups()
    verify(version, build)
    release = ROOT / f"build/releases/v{version}+{build}"
    release.mkdir(parents=True, exist_ok=True)
    dmg_name = f"Mjolnir-{version}-macos-universal.dmg"
    apk_name = f"Mjolnir-{version}-android.apk"
    with tempfile.TemporaryDirectory(prefix="mjolnir-release-") as directory:
        temp = Path(directory)
        stage = temp / "dmg"
        stage.mkdir()
        run("ditto", APP, stage / "Mjolnir.app")
        (stage / "Applications").symlink_to("/Applications")
        dmg = temp / dmg_name
        run("hdiutil", "create", "-volname", "Mjolnir", "-srcfolder", stage,
            "-fs", "HFS+", "-format", "UDZO", dmg)
        run("hdiutil", "verify", dmg)
        mount = temp / "mounted"
        mount.mkdir()
        run("hdiutil", "attach", dmg, "-readonly", "-nobrowse", "-mountpoint", mount)
        try:
            run("codesign", "--verify", "--deep", "--strict", mount / "Mjolnir.app")
            if os.readlink(mount / "Applications") != "/Applications":
                raise RuntimeError("Missing Applications link in disk image")
        finally:
            run("hdiutil", "detach", mount)
        shutil.copy2(dmg, release / dmg_name)
    shutil.copy2(APK, release / apk_name)
    checksums = release / "SHA256SUMS.txt"
    checksums.write_text("".join(f"{sha256(release / name)}  {name}\n" for name in (dmg_name, apk_name)))
    print(f"Release assets: {release}")


if __name__ == "__main__":
    main()
