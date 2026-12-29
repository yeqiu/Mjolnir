import 'dart:io';

import 'package:path_provider/path_provider.dart';

class MjolnirWorkspace {
  MjolnirWorkspace._({
    required this.root,
    required this.fromAndroid,
    required this.cache,
    required this.mediaCache,
    required this.screenshots,
    required this.recordings,
  });

  final Directory root;
  final Directory fromAndroid;
  final Directory cache;
  final Directory mediaCache;
  final Directory screenshots;
  final Directory recordings;

  static MjolnirWorkspace? _instance;
  static Future<MjolnirWorkspace>? _pending;

  // A manually supplied APK takes precedence over the optional portable copy.
  File get mobileApk {
    final local = File('${root.path}/mobile/mjolnir.apk');
    if (!Platform.isWindows || local.existsSync()) return local;
    return File(
      '${File(Platform.resolvedExecutable).parent.path}/data/mobile/mjolnir.apk',
    );
  }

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
      '${Platform.environment[Platform.isWindows ? 'USERPROFILE' : 'HOME'] ?? Directory.current.path}${Platform.pathSeparator}Downloads',
    );
    final workspace = await create(downloads ?? fallback);
    try {
      await workspace.prepareMediaCache();
    } on FileSystemException {
      // Cache maintenance is optional and must not prevent startup.
    }
    return workspace;
  }

  static Future<MjolnirWorkspace> create(Directory downloadsDirectory) async {
    String join(Directory parent, String child) =>
        '${parent.path}${Platform.pathSeparator}$child';
    final root = Directory(join(downloadsDirectory, 'mjolnir'));
    final fromAndroid = Directory(join(root, 'fromAndroid'));
    final legacyToAndroid = Directory(join(root, 'toAndroid'));
    // Never recursively delete user files from an old workspace. Empty legacy
    // directories are removed; non-empty ones are preserved under a backup name.
    if (await legacyToAndroid.exists()) {
      if (await legacyToAndroid.list(followLinks: false).isEmpty) {
        await legacyToAndroid.delete();
      } else {
        final backup = uniqueLocalDirectory(root, 'toAndroid.backup');
        await legacyToAndroid.rename(backup.path);
      }
    }
    final cache = Directory(join(root, 'cache'));
    final mediaCache = Directory(join(cache, 'media'));
    final screenshots = Directory(join(cache, 'screenshots'));
    final recordings = Directory(join(cache, 'recordings'));
    for (final directory in [
      root,
      fromAndroid,
      cache,
      mediaCache,
      screenshots,
      recordings,
    ]) {
      await directory.create(recursive: true);
    }
    return MjolnirWorkspace._(
      root: root,
      fromAndroid: fromAndroid,
      cache: cache,
      mediaCache: mediaCache,
      screenshots: screenshots,
      recordings: recordings,
    );
  }

  static const int _mediaCacheMaxFiles = 100;
  static const int _mediaCacheMaxBytes = 512 * 1024 * 1024;
  static const Duration _mediaCacheMaxAge = Duration(days: 7);

  /// Keeps the cache directories bounded. Media preview files expire by age;
  /// screenshots and recordings are user outputs, so they are only evicted
  /// when their directory exceeds a generous file-count or size cap.
  Future<void> prepareMediaCache() async {
    await mediaCache.create(recursive: true);
    await _pruneDirectory(
      mediaCache,
      maxFiles: _mediaCacheMaxFiles,
      maxBytes: _mediaCacheMaxBytes,
      maxAge: _mediaCacheMaxAge,
    );
    await _pruneDirectory(
      screenshots,
      maxFiles: 200,
      maxBytes: 1024 * 1024 * 1024,
    );
    await _pruneDirectory(
      recordings,
      maxFiles: 50,
      maxBytes: 2 * 1024 * 1024 * 1024,
    );
  }

  static Future<void> _pruneDirectory(
    Directory directory, {
    required int maxFiles,
    required int maxBytes,
    Duration? maxAge,
  }) async {
    if (!await directory.exists()) return;
    final now = DateTime.now();
    final entries = <({File file, DateTime modified, int size})>[];
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! File) continue;
      try {
        final stat = await entity.stat();
        if (maxAge != null && now.difference(stat.modified) > maxAge) {
          await entity.delete();
          continue;
        }
        entries.add((file: entity, modified: stat.modified, size: stat.size));
      } on FileSystemException {
        // A file removed concurrently is already clean.
      }
    }
    entries.sort((a, b) => b.modified.compareTo(a.modified));
    var retainedFiles = 0;
    var retainedBytes = 0;
    for (final entry in entries) {
      final exceedsCount = retainedFiles >= maxFiles;
      final exceedsBytes = retainedBytes + entry.size > maxBytes;
      // Always keep the newest file, even if a single huge video exceeds the
      // soft cap; it may be the file Quick Look is about to open.
      if (retainedFiles > 0 && (exceedsCount || exceedsBytes)) {
        try {
          await entry.file.delete();
        } on FileSystemException {
          // Best-effort cleanup; the next visit will retry.
        }
        continue;
      }
      retainedFiles++;
      retainedBytes += entry.size;
    }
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
