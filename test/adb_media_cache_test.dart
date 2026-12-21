import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mjolnir/services/adb_media_service.dart';

void main() {
  test('reuses a complete cached video without invoking ADB', () async {
    final temp = Directory.systemTemp.createTempSync('mjolnir-media-cache-');
    addTearDown(() => temp.deleteSync(recursive: true));
    const item = AdbMediaItem(
      id: '15',
      displayName: 'movie.mp4',
      mimeType: 'video/mp4',
      type: AdbMediaType.video,
      sizeBytes: 200,
      dateAddedSeconds: 10,
    );
    final target = File('${temp.path}/mjolnir_video_15_10_200.mp4')
      ..writeAsBytesSync(List.filled(200, 1));
    final service = AdbMediaService(adbPath: '/usr/bin/false', serial: 'test');
    final result = await service.saveToCache(item, temp);
    expect(result.path, target.path);
    expect(result.lengthSync(), 200);
  });

  test('rejects a truncated in-memory image read', () async {
    final temp = Directory.systemTemp.createTempSync('mjolnir-media-bytes-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final fixture = File('test/fixtures/sample_image.png').absolute;
    final bytes = fixture.readAsBytesSync();
    final script = File('${temp.path}/adb.sh')
      ..writeAsStringSync("#!/bin/sh\ncat '${fixture.path}'\n");
    expect((await Process.run('/bin/chmod', ['700', script.path])).exitCode, 0);
    final service = AdbMediaService(adbPath: script.path, serial: 'test');
    const base = AdbMediaItem(
      id: '14',
      displayName: 'photo.png',
      mimeType: 'image/png',
      type: AdbMediaType.image,
      sizeBytes: 0,
      dateAddedSeconds: 20,
    );
    final exact = AdbMediaItem(
      id: base.id,
      displayName: base.displayName,
      mimeType: base.mimeType,
      type: base.type,
      sizeBytes: bytes.length,
      dateAddedSeconds: base.dateAddedSeconds,
    );
    expect(await service.loadMediaBytes(exact), bytes);
    final truncated = AdbMediaItem(
      id: base.id,
      displayName: base.displayName,
      mimeType: base.mimeType,
      type: base.type,
      sizeBytes: bytes.length + 1,
      dateAddedSeconds: base.dateAddedSeconds,
    );
    await expectLater(
      service.loadMediaBytes(truncated),
      throwsA(isA<StateError>()),
    );
  });
}
