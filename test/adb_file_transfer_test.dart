import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mjolnir/services/adb_file_service.dart';

/// Exercises only uniquely named test files on an explicitly selected device.
void main() {
  final serial = Platform.environment['MJOLNIR_TEST_SERIAL'];
  final adb = Platform.environment['MJOLNIR_TEST_ADB'];
  test(
    'batched directory metadata and concurrent downloads preserve content',
    () async {
      final service = AdbFileService(adbPath: adb!, serial: serial!);
      final local = await Directory.systemTemp.createTemp(
        'mjolnir-file-transfer-',
      );
      final folder =
          'Mjolnir-transfer-test-${DateTime.now().microsecondsSinceEpoch}';
      final remote = '${AdbFileService.rootPath}/$folder';
      try {
        await service.createDirectory(AdbFileService.rootPath, folder);
        for (final name in ['a', 'b']) {
          final source = Directory('${local.path}/$name')..createSync();
          await File('${source.path}/same name.txt').writeAsString(name);
          await service.uploadDirectory(source, remote);
        }
        expect((await service.listDirectory(remote)).map((item) => item.name), [
          'a',
          'b',
        ]);
        final items = await service.listDirectory('$remote/a');
        expect(items.single.name, 'same name.txt');
        expect(items.single.size, 1);
        final target = Directory('${local.path}/downloads');
        final copies = await Future.wait([
          service.download('$remote/a/same name.txt', target),
          service.download('$remote/b/same name.txt', target),
        ]);
        expect(copies[0].path, isNot(copies[1].path));
        expect(await copies[0].readAsString(), 'a');
        expect(await copies[1].readAsString(), 'b');
        final copiedDirectory = await service.copyDirectoryToComputer(
          '$remote/a',
          target,
        );
        expect(
          await File('${copiedDirectory.path}/same name.txt').readAsString(),
          'a',
        );
        expect((await target.list().toList()).length, 3);
      } finally {
        try {
          await service.delete(remote);
        } finally {
          await local.delete(recursive: true);
        }
      }
    },
    skip: serial == null || adb == null
        ? 'requires explicitly selected Android device'
        : false,
  );
}
