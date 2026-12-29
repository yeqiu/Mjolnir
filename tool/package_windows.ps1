# Build a portable Windows x64 folder. Run on Windows from a Flutter checkout.
$ErrorActionPreference = 'Stop'
Push-Location (Split-Path -Parent $PSScriptRoot)
try {
    $match = Select-String -Path pubspec.yaml -Pattern '^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$'
    if (!$match) { throw 'Expected a version like 1.0.0+1 in pubspec.yaml' }
    $version = $match.Matches[0].Groups[1].Value
    $build = $match.Matches[0].Groups[2].Value
    $release = "build/releases/v$version+$build"
    $bundle = 'build/windows/x64/runner/Release'
    flutter build windows --release
    if ($LASTEXITCODE -ne 0) { throw 'Flutter Windows build failed' }
    foreach ($file in 'mjolnir.exe', 'flutter_windows.dll', 'data/app.so', 'data/icudtl.dat',
                        'data/platform-tools/adb.exe', 'data/platform-tools/AdbWinApi.dll',
                        'data/platform-tools/AdbWinUsbApi.dll', 'data/platform-tools/NOTICE.txt') {
        if (!(Test-Path -LiteralPath "$bundle/$file" -PathType Leaf)) { throw "Missing $file" }
    }
    & "$bundle/data/platform-tools/adb.exe" version
    if ($LASTEXITCODE -ne 0) { throw 'Bundled ADB failed to start' }
    New-Item -ItemType Directory -Force -Path $release | Out-Null
    $apk = "$release/Mjolnir-$version-android.apk"
    $mobile = "$bundle/data/mobile/mjolnir.apk"
    if (Test-Path -LiteralPath $apk) {
        New-Item -ItemType Directory -Force -Path "$bundle/data/mobile" | Out-Null
        Copy-Item -LiteralPath $apk -Destination $mobile -Force
    } elseif (Test-Path -LiteralPath $mobile) {
        throw 'Stale companion APK in build folder. Clean the Windows build and retry.'
    }
    $zip = "$release/Mjolnir-$version-windows-x64.zip"
    Compress-Archive -Path "$bundle/*" -DestinationPath $zip -Force
    Get-FileHash -Algorithm SHA256 -LiteralPath $zip | Format-List
} finally {
    Pop-Location
}
