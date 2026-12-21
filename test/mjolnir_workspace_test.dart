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
      expect(await workspace.mediaCache.exists(), isTrue);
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

  test(
    'preserves a non-empty legacy toAndroid directory as a backup',
    () async {
      final downloads = await Directory.systemTemp.createTemp(
        'mjolnir-legacy-downloads-',
      );
      try {
        final legacy = Directory('${downloads.path}/mjolnir/toAndroid');
        await legacy.create(recursive: true);
        File('${legacy.path}/old-file.txt').writeAsStringSync('keep me');
        final workspace = await MjolnirWorkspace.create(downloads);
        expect(await legacy.exists(), isFalse);
        final backups = workspace.root
            .listSync()
            .whereType<Directory>()
            .where((directory) => directory.path.endsWith('toAndroid.backup'))
            .toList();
        expect(backups, hasLength(1));
        expect(
          File('${backups.single.path}/old-file.txt').readAsStringSync(),
          'keep me',
        );
      } finally {
        await downloads.delete(recursive: true);
      }
    },
  );

  test(
    'prunes expired media cache files without touching fresh files',
    () async {
      final downloads = await Directory.systemTemp.createTemp(
        'mjolnir-prune-downloads-',
      );
      try {
        final workspace = await MjolnirWorkspace.create(downloads);
        final old = File('${workspace.mediaCache.path}/old.mp4')
          ..writeAsBytesSync([1, 2, 3]);
        await old.setLastModified(
          DateTime.now().subtract(const Duration(days: 8)),
        );
        final fresh = File('${workspace.mediaCache.path}/fresh.mp4')
          ..writeAsBytesSync([4, 5, 6]);
        await workspace.prepareMediaCache();
        expect(await old.exists(), isFalse);
        expect(await fresh.exists(), isTrue);
      } finally {
        await downloads.delete(recursive: true);
      }
    },
  );
}
