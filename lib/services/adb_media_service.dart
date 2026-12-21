import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'mjolnir_workspace.dart';
import 'process_runner.dart';

enum AdbMediaType { image, video }

class AdbMediaItem {
  const AdbMediaItem({
    required this.id,
    required this.displayName,
    required this.mimeType,
    required this.type,
    required this.sizeBytes,
    required this.dateAddedSeconds,
    this.width,
    this.height,
    this.durationMs,
  });

  final String id;
  final String displayName;
  final String mimeType;
  final AdbMediaType type;
  final int sizeBytes;
  final int dateAddedSeconds;
  final int? width;
  final int? height;
  final int? durationMs;

  bool get isImage => type == AdbMediaType.image;
  bool get isVideo => type == AdbMediaType.video;

  DateTime? get dateAdded => dateAddedSeconds > 0
      ? DateTime.fromMillisecondsSinceEpoch(dateAddedSeconds * 1000)
      : null;

  Duration? get duration => durationMs != null && durationMs! > 0
      ? Duration(milliseconds: durationMs!)
      : null;

  String get contentUri => switch (type) {
    AdbMediaType.image => 'content://media/external/images/media/$id',
    AdbMediaType.video => 'content://media/external/video/media/$id',
  };

  String get thumbnailUri => '$contentUri/thumbnail';

  String get cacheIdentity =>
      '${type.name}_${id}_${dateAddedSeconds}_$sizeBytes';

  String get fileExtension {
    final dot = displayName.lastIndexOf('.');
    if (dot > 0 && dot < displayName.length - 1) {
      final extension = displayName.substring(dot + 1).toLowerCase();
      if (RegExp(r'^[a-z0-9]{1,8}$').hasMatch(extension)) {
        return '.$extension';
      }
    }
    final normalizedMime = mimeType.toLowerCase();
    const extensions = <String, String>{
      'video/mp4': '.mp4',
      'video/quicktime': '.mov',
      'video/webm': '.webm',
      'video/x-matroska': '.mkv',
      'video/3gpp': '.3gp',
      'video/x-msvideo': '.avi',
      'image/jpeg': '.jpg',
      'image/png': '.png',
      'image/webp': '.webp',
      'image/gif': '.gif',
      'image/heic': '.heic',
      'image/heif': '.heif',
      'image/bmp': '.bmp',
    };
    return extensions[normalizedMime] ?? (isVideo ? '.mp4' : '.jpg');
  }
}

class MediaDownloadCancelled implements Exception {
  const MediaDownloadCancelled();

  @override
  String toString() => '已取消';
}

class MediaDownloadCancelToken {
  Process? _process;
  bool _cancelled = false;

  bool get isCancelled => _cancelled;

  void cancel() {
    _cancelled = true;
    _process?.kill();
  }

  void _attach(Process process) {
    _process = process;
    if (_cancelled) process.kill();
  }

  void _detach(Process process) {
    if (identical(_process, process)) _process = null;
  }
}

typedef MediaDownloadProgress = void Function(int received, int? total);

List<AdbMediaItem> parseAdbMediaQuery(
  String output, {
  required AdbMediaType type,
}) {
  const displayNameMarker = ', _display_name=';
  final items = <AdbMediaItem>[];
  for (final rawLine in output.split('\n')) {
    final line = rawLine.endsWith('\r')
        ? rawLine.substring(0, rawLine.length - 1)
        : rawLine;
    if (!line.startsWith('Row:')) continue;
    final rowMatch = RegExp(r'^Row:\s*\d+\s+(.*)$').firstMatch(line);
    if (rowMatch == null) continue;
    final payload = rowMatch.group(1)!;
    final displayNameIndex = payload.indexOf(displayNameMarker);
    if (displayNameIndex < 0) continue;

    final fields = <String, String>{};
    for (final token in payload.substring(0, displayNameIndex).split(', ')) {
      final separator = token.indexOf('=');
      if (separator <= 0) continue;
      fields[token.substring(0, separator)] = token.substring(separator + 1);
    }

    final id = fields['_id']?.trim() ?? '';
    if (id.isEmpty) continue;
    final rawDisplayName = payload.substring(
      displayNameIndex + displayNameMarker.length,
    );
    final displayName = rawDisplayName.isEmpty || rawDisplayName == 'NULL'
        ? '未命名${type == AdbMediaType.video ? '视频' : '图片'} $id'
        : rawDisplayName;
    final mimeType = fields['mime_type']?.trim().isNotEmpty == true
        ? fields['mime_type']!.trim()
        : (type == AdbMediaType.video ? 'video/*' : 'image/*');
    final sizeBytes = _parseNullableInt(fields['_size']) ?? 0;
    final dateAddedSeconds = _parseNullableInt(fields['date_added']) ?? 0;
    final width = _parseNullableInt(fields['width']);
    final height = _parseNullableInt(fields['height']);
    final durationMs = type == AdbMediaType.video
        ? _parseNullableInt(fields['duration'])
        : null;

    items.add(
      AdbMediaItem(
        id: id,
        displayName: displayName,
        mimeType: mimeType,
        type: type,
        sizeBytes: sizeBytes,
        dateAddedSeconds: dateAddedSeconds,
        width: width,
        height: height,
        durationMs: durationMs,
      ),
    );
  }
  return items;
}

List<AdbMediaItem> filterAdbMedia(
  List<AdbMediaItem> items, {
  AdbMediaType? type,
  String query = '',
}) {
  final normalizedQuery = query.trim().toLowerCase();
  return items.where((item) {
    if (type != null && item.type != type) return false;
    if (normalizedQuery.isEmpty) return true;
    return item.displayName.toLowerCase().contains(normalizedQuery);
  }).toList();
}

List<AdbMediaItem> sortAdbMediaByNewest(List<AdbMediaItem> items) {
  final sorted = <AdbMediaItem>[...items];
  sorted.sort((a, b) {
    final dateOrder = b.dateAddedSeconds.compareTo(a.dateAddedSeconds);
    if (dateOrder != 0) return dateOrder;
    final nameOrder = a.displayName.toLowerCase().compareTo(
      b.displayName.toLowerCase(),
    );
    return nameOrder != 0 ? nameOrder : a.contentUri.compareTo(b.contentUri);
  });
  return sorted;
}

int? _parseNullableInt(String? value) {
  if (value == null || value == 'NULL' || value.isEmpty) return null;
  return int.tryParse(value);
}

class _AsyncSemaphore {
  _AsyncSemaphore(this._available);

  int _available;
  final Queue<Completer<void>> _waiters = Queue<Completer<void>>();

  Future<void> acquire() {
    if (_available > 0) {
      _available--;
      return Future<void>.value();
    }
    final completer = Completer<void>();
    _waiters.add(completer);
    return completer.future;
  }

  void release() {
    if (_waiters.isNotEmpty) {
      _waiters.removeFirst().complete();
    } else {
      _available++;
    }
  }
}

class AdbMediaService {
  AdbMediaService({required this.adbPath, required this.serial});

  final String adbPath;
  final String serial;

  static const String _videoUri = 'content://media/external/video/media';
  static const String _imageUri = 'content://media/external/images/media';
  static const int _maxThumbnailCacheEntries = 400;
  static const int _maxThumbnailBytes = 4 * 1024 * 1024;

  final _AsyncSemaphore _thumbnailLimiter = _AsyncSemaphore(6);
  final Map<String, Uint8List> _thumbnailCache = {};
  final Map<String, Future<Uint8List?>> _thumbnailRequests = {};

  Future<List<AdbMediaItem>> loadLibrary() async {
    final results = await Future.wait([
      _queryMedia(AdbMediaType.video),
      _queryMedia(AdbMediaType.image),
    ]);
    return sortAdbMediaByNewest(<AdbMediaItem>[...results[0], ...results[1]]);
  }

  final _mediaPaths = <String, String>{};

  Future<List<AdbMediaItem>> _queryMedia(
    AdbMediaType type, {
    String? id,
  }) async {
    final isVideo = type == AdbMediaType.video;
    final baseUri = isVideo ? _videoUri : _imageUri;
    final uri = id == null ? baseUri : '$baseUri/$id';
    final projection = isVideo
        ? '_id:mime_type:duration:_size:date_added:width:height:_data:_display_name'
        : '_id:mime_type:_size:date_added:width:height:_data:_display_name';
    final command =
        'content query --uri $uri --projection $projection '
        '--sort "date_added DESC"';
    String output;
    try {
      output = await _runContent(command, '读取手机相册');
    } catch (_) {
      output = await _runContent(command.replaceFirst(':_data', ''), '读取手机相册');
    }
    final items = parseAdbMediaQuery(output, type: type);
    final byId = {for (final item in items) item.id: item};
    if (id == null) {
      _mediaPaths.removeWhere((key, _) => key.startsWith('${type.name}_'));
    }
    // Paths originate only from this desktop's MediaStore query. Phone-supplied
    // JSON never supplies a path to adb pull.
    for (final line in output.split('\n')) {
      final dataStart = line.indexOf(', _data=');
      final nameStart = line.indexOf(', _display_name=');
      final rowId = RegExp(r'_id=(\d+)').firstMatch(line)?.group(1);
      final item = byId[rowId];
      if (item == null || dataStart < 0 || nameStart <= dataStart) continue;
      final path = line.substring(dataStart + ', _data='.length, nameStart);
      final safePath =
          (path.startsWith('/storage/emulated/0/') ||
              path.startsWith('/sdcard/')) &&
          !path.contains('\x00') &&
          !path.split('/').contains('..') &&
          path.split('/').last == item.displayName &&
          item.sizeBytes > 0;
      if (safePath) _mediaPaths[item.cacheIdentity] = path;
    }
    if (id != null &&
        items.isEmpty &&
        !output.trim().startsWith('No result found')) {
      throw StateError('无法确认手机媒体记录是否存在');
    }
    return items;
  }

  Future<String> _runContent(String command, String operation) async {
    final result = await runProcess(adbPath, [
      '-s',
      serial,
      'shell',
      command,
    ], timeout: const Duration(seconds: 60));
    final stdout = '${result.stdout}';
    final stderr = '${result.stderr}'.trim();
    if (result.exitCode != 0 ||
        '$stdout\n$stderr'.contains('Error while accessing provider') ||
        RegExp(
          r'^(?:Error:|\S*Exception:)',
          multiLine: true,
        ).hasMatch('$stdout\n$stderr')) {
      throw StateError(
        '$operation 失败：${stderr.isNotEmpty
            ? stderr
            : stdout.trim().isNotEmpty
            ? stdout.trim()
            : 'ADB 返回 ${result.exitCode}'}',
      );
    }
    return stdout;
  }

  /// Remove only the selected MediaStore row (and the file it represents).
  /// Do not fall back to deleting by filename or an entire collection.
  Future<void> deleteItem(AdbMediaItem item) async {
    if (!RegExp(r'^[1-9]\d*$').hasMatch(item.id)) {
      throw const FormatException('无效的媒体编号');
    }
    final before = await _queryMedia(item.type, id: item.id);
    if (before.length != 1 ||
        before.single.cacheIdentity != item.cacheIdentity ||
        before.single.displayName != item.displayName) {
      throw StateError('该媒体已发生变化，请刷新相册后重试');
    }
    await _runContent('content delete --uri ${item.contentUri}', '删除手机媒体');
    if ((await _queryMedia(item.type, id: item.id)).isNotEmpty) {
      throw StateError('手机媒体未被删除，请检查设备权限');
    }
    _thumbnailCache.remove(item.cacheIdentity);
  }

  Future<Uint8List?> loadThumbnail(AdbMediaItem item) async {
    final key = item.cacheIdentity;
    final cached = _thumbnailCache.remove(key);
    if (cached != null) {
      _thumbnailCache[key] = cached;
      return cached;
    }
    final existingRequest = _thumbnailRequests[key];
    if (existingRequest != null) return existingRequest;
    final request = _loadThumbnail(item);
    _thumbnailRequests[key] = request;
    try {
      return await request;
    } finally {
      _thumbnailRequests.remove(key);
    }
  }

  Future<Uint8List?> _loadThumbnail(AdbMediaItem item) async {
    await _thumbnailLimiter.acquire();
    Process? process;
    try {
      final cached = _thumbnailCache.remove(item.cacheIdentity);
      if (cached != null) {
        _thumbnailCache[item.cacheIdentity] = cached;
        return cached;
      }
      process = await Process.start(adbPath, [
        '-s',
        serial,
        'exec-out',
        'content',
        'read',
        '--uri',
        item.thumbnailUri,
      ]);
      final errorsFuture = process.stderr.transform(utf8.decoder).join();
      final builder = BytesBuilder(copy: false);
      var tooLarge = false;
      await for (final chunk in process.stdout) {
        builder.add(chunk);
        if (builder.length > _maxThumbnailBytes) {
          tooLarge = true;
          process.kill();
          break;
        }
      }
      final exitCode = await process.exitCode.timeout(
        const Duration(seconds: 30),
        onTimeout: () {
          process?.kill();
          return -1;
        },
      );
      await errorsFuture;
      if (tooLarge || exitCode != 0) return null;
      final bytes = builder.takeBytes();
      if (!_hasSupportedImageMagic(bytes)) return null;
      _thumbnailCache[item.cacheIdentity] = bytes;
      if (_thumbnailCache.length > _maxThumbnailCacheEntries) {
        _thumbnailCache.remove(_thumbnailCache.keys.first);
      }
      return bytes;
    } catch (_) {
      process?.kill();
      return null;
    } finally {
      _thumbnailLimiter.release();
    }
  }

  /// Reads media bytes into memory without creating a user-visible local file.
  /// This is used for image preview and direct image clipboard writes.
  Future<Uint8List> loadMediaBytes(
    AdbMediaItem item, {
    int maxBytes = 128 * 1024 * 1024,
  }) async {
    Process? process;
    try {
      process = await Process.start(adbPath, [
        '-s',
        serial,
        'exec-out',
        'content',
        'read',
        '--uri',
        item.contentUri,
      ]);
      final errors = process.stderr.transform(utf8.decoder).join();
      final builder = BytesBuilder(copy: false);
      await for (final chunk in process.stdout) {
        builder.add(chunk);
        if (builder.length > maxBytes) {
          process.kill();
          throw StateError('媒体文件超过 ${maxBytes ~/ 1024 ~/ 1024} MB，无法载入内存');
        }
      }
      final code = await process.exitCode.timeout(
        const Duration(minutes: 5),
        onTimeout: () {
          process?.kill();
          return -1;
        },
      );
      final stderr = (await errors).trim();
      final bytes = builder.takeBytes();
      if (code != 0 || bytes.isEmpty) {
        throw StateError('读取手机媒体失败${stderr.isEmpty ? '' : '：$stderr'}');
      }
      if (item.isImage && !_hasSupportedImageMagic(bytes)) {
        throw const FormatException('手机返回的内容不是可识别的图片');
      }
      if (item.sizeBytes > 0 && bytes.length != item.sizeBytes) {
        throw StateError('读取手机媒体不完整（${bytes.length}/${item.sizeBytes} 字节）');
      }
      return bytes;
    } on TimeoutException {
      process?.kill();
      throw StateError('读取手机媒体超时');
    } finally {
      process?.kill();
    }
  }

  Future<bool> _pullMedia(
    AdbMediaItem item,
    File part,
    MediaDownloadProgress? onProgress,
    MediaDownloadCancelToken? cancelToken,
  ) async {
    final path = _mediaPaths[item.cacheIdentity];
    if (path == null) return false;
    Process? process;
    Timer? progress;
    try {
      process = await Process.start(adbPath, [
        '-s',
        serial,
        'pull',
        path,
        part.path,
      ]);
      cancelToken?._attach(process);
      final stdout = process.stdout.drain<void>();
      final stderr = process.stderr.drain<void>();
      final total = item.sizeBytes > 0 ? item.sizeBytes : null;
      onProgress?.call(0, total);
      progress = Timer.periodic(const Duration(milliseconds: 150), (_) {
        final stat = part.statSync();
        if (stat.type == FileSystemEntityType.file) {
          onProgress?.call(stat.size, total);
        }
      });
      final code = await process.exitCode.timeout(
        const Duration(minutes: 30),
        onTimeout: () {
          process!.kill();
          return -1;
        },
      );
      await Future.wait([stdout, stderr]);
      if (cancelToken?.isCancelled == true) {
        throw const MediaDownloadCancelled();
      }
      if (code != 0 || !await part.exists()) return false;
      final length = await part.length();
      return length > 0 &&
          (total == null || total == length) &&
          !await _looksLikeErrorText(part);
    } on MediaDownloadCancelled {
      rethrow;
    } catch (_) {
      return false;
    } finally {
      progress?.cancel();
      if (process != null) {
        process.kill();
        cancelToken?._detach(process);
      }
    }
  }

  /// Saves media under a stable cache name and reuses a complete existing
  /// file. Used for video playback and clipboard file references.
  Future<File> saveToCache(
    AdbMediaItem item,
    Directory destination, {
    MediaDownloadProgress? onProgress,
    MediaDownloadCancelToken? cancelToken,
  }) async {
    await destination.create(recursive: true);
    final target = File(
      '${destination.path}${Platform.pathSeparator}${_reusableFileName(item)}',
    );
    if (await target.exists()) {
      final length = await target.length();
      if (length > 0 && (item.sizeBytes <= 0 || length == item.sizeBytes)) {
        onProgress?.call(length, item.sizeBytes > 0 ? item.sizeBytes : length);
        return target;
      }
      await target.delete();
    }
    final downloaded = await saveToComputer(
      item,
      destination,
      onProgress: onProgress,
      cancelToken: cancelToken,
    );
    if (downloaded.path == target.path) return downloaded;
    if (await target.exists()) await target.delete();
    return downloaded.renameSync(target.path);
  }

  Future<File> saveToComputer(
    AdbMediaItem item,
    Directory destination, {
    MediaDownloadProgress? onProgress,
    MediaDownloadCancelToken? cancelToken,
  }) async {
    await destination.create(recursive: true);
    final staging = await destination.createTemp('.mjolnir_media_');
    final part = File('${staging.path}${Platform.pathSeparator}media.part');
    try {
      if (cancelToken?.isCancelled == true) {
        throw const MediaDownloadCancelled();
      }
      if (await _pullMedia(item, part, onProgress, cancelToken)) {
        final length = part.lengthSync();
        onProgress?.call(length, item.sizeBytes > 0 ? item.sizeBytes : length);
        if (cancelToken?.isCancelled == true) {
          throw const MediaDownloadCancelled();
        }
        final target = uniqueLocalFile(destination, _safeLocalName(item));
        part.renameSync(target.path);
        return target;
      }
      if (cancelToken?.isCancelled == true) {
        throw const MediaDownloadCancelled();
      }
      final partialType = await FileSystemEntity.type(part.path);
      if (partialType == FileSystemEntityType.directory) {
        await Directory(part.path).delete(recursive: true);
      } else if (partialType == FileSystemEntityType.file) {
        await part.delete();
      }
      final process = await Process.start(adbPath, [
        '-s',
        serial,
        'exec-out',
        'content',
        'read',
        '--uri',
        item.contentUri,
      ]);
      cancelToken?._attach(process);
      final errorsFuture = process.stderr.transform(utf8.decoder).join();
      final total = item.sizeBytes > 0 ? item.sizeBytes : null;
      onProgress?.call(0, total);

      IOSink? sink;
      var received = 0;
      var lastReport = DateTime.fromMillisecondsSinceEpoch(0);
      try {
        sink = part.openWrite();
        // Stream via the sink so disk backpressure regulates ADB reads.
        await sink.addStream(
          process.stdout.takeWhile((_) => cancelToken?.isCancelled != true).map(
            (chunk) {
              received += chunk.length;
              final now = DateTime.now();
              if (now.difference(lastReport) >=
                      const Duration(milliseconds: 100) ||
                  received == total) {
                lastReport = now;
                onProgress?.call(received, total);
              }
              return chunk;
            },
          ),
        );
        await sink.flush();
        await sink.close();
      } catch (_) {
        process.kill();
        cancelToken?._detach(process);
        try {
          await sink?.close();
        } catch (_) {
          // A failed stream may have already closed the file.
        }
        if (cancelToken?.isCancelled == true) {
          throw const MediaDownloadCancelled();
        }
        rethrow;
      }

      final exitCode = await process.exitCode.timeout(
        const Duration(minutes: 30),
        onTimeout: () {
          process.kill();
          return -1;
        },
      );
      cancelToken?._detach(process);
      final errors = (await errorsFuture).trim();

      if (cancelToken?.isCancelled == true) {
        if (await part.exists()) await part.delete();
        throw const MediaDownloadCancelled();
      }
      if (exitCode != 0) {
        if (await part.exists()) await part.delete();
        throw StateError('读取手机媒体失败${errors.isEmpty ? '' : '：$errors'}');
      }
      if (!await part.exists()) {
        throw StateError('读取手机媒体失败：未生成文件');
      }
      final length = await part.length();
      if (length == 0) {
        await part.delete();
        throw StateError('读取手机媒体失败：文件为空');
      }
      if (total != null && length != total) {
        await part.delete();
        throw StateError('读取手机媒体失败：文件大小不一致（$length / $total）');
      }
      if (await _looksLikeErrorText(part)) {
        await part.delete();
        throw StateError('读取手机媒体失败，文件可能已从手机移除');
      }
      // Another transfer may have completed while this file was being read.
      // Pick the final unused name and rename without an async gap.
      final finalTarget = uniqueLocalFile(destination, _safeLocalName(item));
      part.renameSync(finalTarget.path);
      onProgress?.call(length, total ?? length);
      return finalTarget;
    } finally {
      await staging.delete(recursive: true);
    }
  }

  Future<bool> _looksLikeErrorText(File file) async {
    final length = await file.length();
    final handle = await file.open();
    try {
      final head = await handle.read(length < 128 ? length : 128);
      final text = latin1.decode(head, allowInvalid: true);
      return text.startsWith('Error while accessing provider') ||
          text.contains('FileNotFoundException') ||
          text.contains('No item at content://');
    } finally {
      await handle.close();
    }
  }

  bool _hasSupportedImageMagic(Uint8List bytes) {
    if (bytes.length < 12) return false;
    final isJpeg = bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF;
    final isPng =
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A;
    final isWebp =
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50;
    return isJpeg || isPng || isWebp;
  }

  String _reusableFileName(AdbMediaItem item) {
    final identity = item.cacheIdentity.replaceAll(
      RegExp(r'[^A-Za-z0-9._-]'),
      '_',
    );
    return 'mjolnir_$identity${item.fileExtension}';
  }

  String _safeLocalName(AdbMediaItem item) {
    var name = item.displayName
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), '_')
        .trim();
    if (name.isEmpty || name == '.' || name == '..') {
      name = 'media_${item.id}${item.fileExtension}';
    }
    const knownMediaExtensions = {
      '.mp4',
      '.m4v',
      '.mov',
      '.mkv',
      '.webm',
      '.3gp',
      '.avi',
      '.jpg',
      '.jpeg',
      '.png',
      '.webp',
      '.gif',
      '.heic',
      '.heif',
      '.bmp',
    };
    final dot = name.lastIndexOf('.');
    final extension = dot > 0 ? name.substring(dot).toLowerCase() : '';
    if (!knownMediaExtensions.contains(extension)) {
      name = '$name${item.fileExtension}';
    }
    return name;
  }
}
