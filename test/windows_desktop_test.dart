import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mjolnir/services/scrcpy_manager.dart';

void main() {
  test('Windows scrcpy preserves the EXE, server and DLL together', () async {
    final temp = await Directory.systemTemp.createTemp('mjolnir-win-');
    addTearDown(() => temp.delete(recursive: true));
    final source = Archive();
    for (final name in ['scrcpy.exe', 'scrcpy-server', 'SDL2.dll']) {
      source.addFile(ArchiveFile.string('scrcpy-win64-v9/$name', name));
    }
    final archive = await File('${temp.path}/archive.zip')
        .writeAsBytes(ZipEncoder().encodeBytes(source));
    final output = await Directory('${temp.path}/解压 目录').create();
    await extractWindowsScrcpy(archive, output);
    for (final name in ['scrcpy.exe', 'scrcpy-server', 'SDL2.dll']) {
      expect(
        await File('${output.path}/scrcpy-win64-v9/$name').readAsString(),
        name,
      );
    }
  });

  test('scrcpy rejects Windows drive, network, and parent paths', () {
    for (final path in [
      r'C:\app.exe',
      r'\\server\foo',
      '../foo',
      r'bin\..\file',
      r'bin\.. \file',
      '/foo',
      'file:stream',
    ]) {
      expect(isSafeScrcpyEntry(path), isFalse, reason: path);
    }
    expect(isSafeScrcpyEntry(r'scrcpy-win64-v9\scrcpy.exe'), isTrue);
    expect(isSafeScrcpyEntry('./scrcpy-macos-x86_64/scrcpy'), isTrue);
  });

  test('Windows ADB dependencies and native app icon are present', () async {
    for (final name in ['adb.exe', 'AdbWinApi.dll', 'AdbWinUsbApi.dll']) {
      final file = File('windows/platform-tools/$name');
      expect(await file.openRead(0, 2).expand((chunk) => chunk).toList(), [
        77,
        90,
      ], reason: name);
    }
    final icon = await File('windows/runner/resources/app_icon.ico')
        .readAsBytes();
    expect(icon.take(4), [0, 0, 1, 0]);
    expect(icon[4], greaterThanOrEqualTo(6));
  });
}
