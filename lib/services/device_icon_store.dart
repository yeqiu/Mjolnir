import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

/// Keeps cropped icons local to this desktop, keyed like device remarks.
class DeviceIconStore {
  DeviceIconStore({Directory? directory}) : _overrideDirectory = directory;

  final Directory? _overrideDirectory;
  final _icons = <String, Uint8List>{};
  late final Future<Directory> _directory = _load();

  // A 256px PNG with alpha fits comfortably in this limit.
  static const _maxIconBytes = 512 * 1024;
  static final _iconName = RegExp(r'^[A-Za-z0-9_-]+={0,2}\.png$');

  static String _fileName(String identity) =>
      '${base64Url.encode(utf8.encode(identity))}.png';

  Future<void> load() async => await _directory;

  Future<Directory> _load() async {
    final directory =
        _overrideDirectory ??
        Directory(
          '${(await getApplicationSupportDirectory()).path}/device-icons',
        );
    if (!await directory.exists()) return directory;
    await for (final entry in directory.list(followLinks: false)) {
      final name = entry.uri.pathSegments.last;
      if (entry is! File || !_iconName.hasMatch(name)) continue;
      try {
        if (await entry.length() > _maxIconBytes) continue;
        final bytes = await entry.readAsBytes();
        if (bytes.isNotEmpty) _icons[name] = bytes;
      } on FileSystemException {
        // An unavailable icon must not prevent the other devices from loading.
      }
    }
    return directory;
  }

  Uint8List? iconForIdentity(String identity) => _icons[_fileName(identity)];

  Future<void> save(String identity, Uint8List bytes) async {
    if (bytes.isEmpty || bytes.length > _maxIconBytes) {
      throw const FormatException('裁剪后的图标大小无效');
    }
    final directory = await _directory;
    await directory.create(recursive: true);
    final name = _fileName(identity);
    final staging = await directory.createTemp('pending-');
    try {
      final file = await File('${staging.path}/$name').writeAsBytes(bytes);
      await file.rename('${directory.path}/$name');
      _icons[name] = bytes;
    } finally {
      try {
        await staging.delete(recursive: true);
      } on FileSystemException {
        // A stale staging directory is ignored by _load.
      }
    }
  }

  Future<void> migrateIdentity(String from, String to) async {
    if (from == to || from.isEmpty || to.isEmpty) return;
    final sourceName = _fileName(from);
    final targetName = _fileName(to);
    final source = _icons[sourceName];
    if (source == null) return;
    final directory = await _directory;
    await directory.create(recursive: true);
    final target = File('${directory.path}/$targetName');
    final sourceFile = File('${directory.path}/$sourceName');
    if (!await target.exists()) {
      if (await sourceFile.exists()) {
        await sourceFile.rename(target.path);
      } else {
        await target.writeAsBytes(source);
      }
      _icons[targetName] = source;
    }
    _icons.remove(sourceName);
    try {
      if (await sourceFile.exists()) await sourceFile.delete();
    } on FileSystemException {
      // The migrated target is already usable; stale cleanup can retry later.
    }
  }
}
