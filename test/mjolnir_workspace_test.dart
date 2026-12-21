import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mjolnir/services/mjolnir_workspace.dart';

void main() {
  test('creates mjolnir transfer and cache directories', () async {
    final downloads = await Directory.systemTemp.createTemp(
      'mjolnir-downloads-',
    );
    try {
      await Directory('${downloads.path}/mjolnir/toAndroid')
          .create(recursive: true);
      final workspace = await MjolnirWorkspace.create(downloads);
      expect(await workspace.root.exists(), isTrue);
      expect(workspace.root.path, endsWith('${Platform.pathSeparator}mjolnir'));
      expect(await workspace.fromAndroid.exists(), isTrue);
      final legacy = Directory('${downloads.path}/mjolnir/toAndroid');
      expect(await legacy.exists(), isFalse);
      expect(await workspace.cache.exists(), isTrue);
      expect(await workspace.screenshots.exists(), isTrue);
      expect(await workspace.recordings.exists(), isTrue);
      expect(workspace.fromAndroid.parent.path, workspace.root.path);
      expect(workspace.cache.parent.path, workspace.root.path);
    } finally {
      await downloads.delete(recursive: true);
    }
  });

  test('unique local file avoids overwriting existing transfers', () async {
    final directory = await Directory.systemTemp.createTemp('mjolnir-files-');
    try {
      await File('${directory.path}/photo.jpg').writeAsString('first');
      final next = uniqueLocalFile(directory, 'photo.jpg');
      expect(next.path, endsWith('photo (1).jpg'));
    } finally {
      await directory.delete(recursive: true);
    }
  });
}
