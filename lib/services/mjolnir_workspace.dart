import 'dart:io';

import 'package:path_provider/path_provider.dart';

class MjolnirWorkspace {
  MjolnirWorkspace._({
    required this.root,
    required this.fromAndroid,
    required this.cache,
    required this.screenshots,
    required this.recordings,
  });

  final Directory root;
  final Directory fromAndroid;
  final Directory cache;
  final Directory screenshots;
  final Directory recordings;

  static MjolnirWorkspace? _instance;
  static Future<MjolnirWorkspace>? _pending;

  static Future<MjolnirWorkspace> ensure() {
    if (_instance != null) return Future.value(_instance);
    final pending = _pending;
    if (pending != null) return pending;
    final future = _ensure().then((value) {
      _instance = value;
      return value;
    });
    _pending = future;
    return future.whenComplete(() => _pending = null);
  }

  static Future<MjolnirWorkspace> _ensure() async {
    final downloads = await getDownloadsDirectory();
    final fallback = Directory(
      '${Platform.environment['HOME'] ?? Directory.current.path}${Platform.pathSeparator}Downloads',
    );
    return create(downloads ?? fallback);
  }

  static Future<MjolnirWorkspace> create(Directory downloadsDirectory) async {
    String join(Directory parent, String child) =>
        '${parent.path}${Platform.pathSeparator}$child';
    final root = Directory(join(downloadsDirectory, 'mjolnir'));
    final fromAndroid = Directory(join(root, 'fromAndroid'));
    final legacyToAndroid = Directory(join(root, 'toAndroid'));
    if (await legacyToAndroid.exists()) {
      await legacyToAndroid.delete(recursive: true);
    }
    final cache = Directory(join(root, 'cache'));
    final screenshots = Directory(join(cache, 'screenshots'));
    final recordings = Directory(join(cache, 'recordings'));
    for (final directory in [
      root,
      fromAndroid,
      cache,
      screenshots,
      recordings,
    ]) {
      await directory.create(recursive: true);
    }
    return MjolnirWorkspace._(
      root: root,
      fromAndroid: fromAndroid,
      cache: cache,
      screenshots: screenshots,
      recordings: recordings,
    );
  }
}

File uniqueLocalFile(Directory directory, String baseName) {
  final dot = baseName.lastIndexOf('.');
  final stem = dot > 0 ? baseName.substring(0, dot) : baseName;
  final extension = dot > 0 ? baseName.substring(dot) : '';
  var candidate = File('${directory.path}${Platform.pathSeparator}$baseName');
  var suffix = 1;
  while (candidate.existsSync()) {
    candidate = File(
      '${directory.path}${Platform.pathSeparator}$stem ($suffix)$extension',
    );
    suffix++;
  }
  return candidate;
}

Directory uniqueLocalDirectory(Directory directory, String baseName) {
  var candidate = Directory(
    '${directory.path}${Platform.pathSeparator}$baseName',
  );
  var suffix = 1;
  while (candidate.existsSync()) {
    candidate = Directory(
      '${directory.path}${Platform.pathSeparator}$baseName ($suffix)',
    );
    suffix++;
  }
  return candidate;
}

String timestampForFile(DateTime time) {
  String two(int value) => value.toString().padLeft(2, '0');
  return '${time.year}${two(time.month)}${two(time.day)}_${two(time.hour)}${two(time.minute)}${two(time.second)}';
}
