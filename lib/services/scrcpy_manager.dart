import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path_provider/path_provider.dart';

import 'macos_bridge.dart';
import 'process_runner.dart';

class ScrcpyInstallException implements Exception {
  ScrcpyInstallException(this.stage, this.cause);

  final String stage;
  final Object cause;

  @override
  String toString() => '$stage 失败：$cause';
}

class ScrcpyManager {
  ScrcpyManager({Uri? releaseUri})
    : releaseUri =
          releaseUri ??
          Uri.https(
            'api.github.com',
            '/repos/Genymobile/scrcpy/releases/latest',
          );

  final Uri releaseUri;

  Future<void> openProjectPage() =>
      openDesktopTarget('https://github.com/Genymobile/scrcpy');

  Process? _process;
  bool installing = false;
  bool get running => _process != null;
  String? runningSerial;
  String? progress;
  int downloadReceived = 0;
  int? downloadTotal;

  /// Fraction of the archive download, or null while the current phase has no
  /// measurable byte total (metadata lookup, extraction, etc.).
  double? get downloadFraction {
    final total = downloadTotal;
    if (total == null || total <= 0) return null;
    return (downloadReceived / total).clamp(0.0, 1.0);
  }

  Future<Directory> get _directory async {
    final support = await getApplicationSupportDirectory();
    return Directory('${support.path}/scrcpy');
  }

  Future<String?> get installedVersion async {
    final directory = await _directory;
    final file = File('${directory.path}/version');
    if (!await file.exists()) return null;
    final value = (await file.readAsString()).trim();
    return value.isEmpty ? null : value;
  }

  Future<File?> get executable async {
    final directory = await _directory;
    final marker = File('${directory.path}/executable');
    if (!await marker.exists()) return null;
    final relative = (await marker.readAsString()).trim();
    if (!isSafeScrcpyEntry(relative)) {
      return null;
    }
    final file = File('${directory.path}/$relative');
    return await file.exists() ? file : null;
  }

  Future<void> install(void Function() onChange) async {
    if (installing) throw StateError('scrcpy 正在安装');
    installing = true;
    downloadReceived = 0;
    downloadTotal = null;
    progress = '获取 scrcpy 版本';
    onChange();
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    Directory? temp;
    try {
      Future<HttpClientResponse> get(Uri uri, {int? rangeStart}) async {
        final request = await client
            .getUrl(uri)
            .timeout(const Duration(seconds: 30));
        request.headers.set(HttpHeaders.userAgentHeader, 'Mjolnir');
        request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        if (rangeStart != null && rangeStart > 0) {
          request.headers.set(HttpHeaders.rangeHeader, 'bytes=$rangeStart-');
        }
        final response = await request.close().timeout(
          const Duration(seconds: 30),
        );
        if (response.statusCode != 200 &&
            !(rangeStart != null &&
                (response.statusCode == 206 || response.statusCode == 416))) {
          response.listen(null).cancel().ignore();
          throw HttpException('服务器返回 HTTP ${response.statusCode}', uri: uri);
        }
        return response;
      }

      final response = await get(releaseUri);
      final release = jsonDecode(
        await response
            .timeout(const Duration(seconds: 30))
            .transform(utf8.decoder)
            .join(),
      ) as Map<String, dynamic>;
      final version = '${release['tag_name'] ?? ''}';
      final platform = Platform.isWindows
          ? 'win64'
          : macScrcpyPlatform(
              (await runProcess(
                '/usr/bin/uname',
                ['-m'],
                timeout: const Duration(seconds: 10),
              )).stdout.toString().trim(),
            );
      final extension = Platform.isWindows ? 'zip' : 'tar.gz';
      final assets = (release['assets'] as List).cast<Map<String, dynamic>>();
      final asset = assets
          .where(
            (item) =>
                (item['name'] as String).startsWith('scrcpy-$platform-') &&
                (item['name'] as String).endsWith('.$extension'),
          )
          .firstOrNull;
      if (asset == null) throw StateError('发行版本缺少适用于 $platform 的安装包');
      final sums = assets
          .where((item) => item['name'] == 'SHA256SUMS.txt')
          .firstOrNull;
      if (sums == null) throw StateError('发行版本缺少 SHA256SUMS.txt');
      progress = '获取 scrcpy 校验信息';
      onChange();
      final checksums = await (await get(
        Uri.parse(sums['browser_download_url'] as String),
      )).timeout(const Duration(seconds: 30)).transform(utf8.decoder).join();
      final name = asset['name'] as String;
      final line = checksums
          .split('\n')
          .where((line) => line.trim().endsWith(name))
          .firstOrNull;
      if (line == null) throw StateError('未找到发行包校验值');
      final expected = line.trim().split(RegExp(r'\s+')).first.toLowerCase();
      if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(expected)) {
        throw StateError('校验值格式错误');
      }
      final assetUrl = asset['browser_download_url'] as String;
      final assetSize = asset['size'] is int && (asset['size'] as int) > 0
          ? asset['size'] as int
          : null;
      final support = await getApplicationSupportDirectory();
      final downloadDirectory = Directory('${support.path}/scrcpy-download');
      await downloadDirectory.create(recursive: true);
      final archive = File('${downloadDirectory.path}/archive.$extension');
      final metadata = File('${downloadDirectory.path}/metadata.json');
      var existing = 0;
      if (await archive.exists() && await metadata.exists()) {
        try {
          final saved = jsonDecode(await metadata.readAsString()) as Map;
          if (saved['url'] == assetUrl) existing = await archive.length();
        } catch (_) {
          existing = 0;
        }
      }
      var archiveComplete = false;
      if (existing > 0) {
        progress = '检查 scrcpy 已下载文件';
        onChange();
        final existingHash = (await sha256.bind(archive.openRead()).first)
            .toString();
        archiveComplete = existingHash == expected;
      }
      if (!archiveComplete) {
        if (assetSize != null && existing >= assetSize) existing = 0;
        if (existing == 0 && await archive.exists()) await archive.delete();
        await metadata.writeAsString(
          jsonEncode({'url': assetUrl, 'version': version}),
        );
        progress = existing > 0 ? '继续下载 scrcpy' : '下载 scrcpy';
        downloadReceived = existing;
        downloadTotal = assetSize;
        onChange();
        final uri = Uri.parse(assetUrl);
        var download = await get(
          uri,
          rangeStart: existing > 0 ? existing : null,
        );
        if (download.statusCode == 416) {
          await download.listen(null).cancel();
          await archive.delete();
          existing = 0;
          downloadReceived = 0;
          progress = '下载 scrcpy';
          onChange();
          download = await get(uri);
        }
        final append = existing > 0 && download.statusCode == 206;
        final range = download.headers.value(HttpHeaders.contentRangeHeader);
        final rangeMatch = range == null
            ? null
            : RegExp(r'^bytes (\d+)-(\d+)/(\d+|\*)$').firstMatch(range);
        if (download.statusCode == 206 &&
            (rangeMatch == null ||
                int.parse(rangeMatch.group(1)!) != existing)) {
          throw const HttpException('服务器返回的续传范围无效');
        }
        if (!append) {
          existing = 0;
          progress = '下载 scrcpy';
        }
        final contentLength = download.contentLength;
        final rangeTotal = rangeMatch == null
            ? null
            : int.tryParse(rangeMatch.group(3)!);
        downloadReceived = existing;
        downloadTotal =
            rangeTotal ??
            (contentLength >= 0 ? existing + contentLength : assetSize);
        onChange();
        final file = await archive.open(
          mode: append ? FileMode.append : FileMode.write,
        );
        final clock = Stopwatch()..start();
        var lastUpdate = -100;
        try {
          await for (final chunk in download.timeout(
            const Duration(seconds: 30),
          )) {
            await file.writeFrom(chunk);
            downloadReceived += chunk.length;
            final now = clock.elapsedMilliseconds;
            if (now - lastUpdate >= 100 || downloadReceived == downloadTotal) {
              lastUpdate = now;
              onChange();
            }
          }
        } finally {
          await file.close();
        }
        if (downloadTotal != null && downloadReceived != downloadTotal) {
          throw const HttpException('下载文件不完整，请重试继续下载');
        }
        onChange();
      }
      progress = '校验 scrcpy 安装包';
      onChange();
      final actual = (await sha256.bind(archive.openRead()).first).toString();
      if (actual != expected) {
        await archive.delete();
        await metadata.delete();
        throw StateError('scrcpy 校验失败');
      }
      progress = '安装 scrcpy';
      downloadTotal = null;
      onChange();
      // Stage beside the final install so the rename stays on one volume.
      temp = await support.createTemp('.scrcpy-install-');
      final extraction = Directory('${temp.path}/extracted');
      await extraction.create();
      if (Platform.isWindows) {
        await extractWindowsScrcpy(archive, extraction);
      } else {
        final listing = await runProcess('/usr/bin/tar', [
          '-tzf',
          archive.path,
        ], timeout: const Duration(minutes: 2));
        if (listing.exitCode != 0) {
          throw StateError('无法读取发行包：${listing.stderr}');
        }
        final entries = const LineSplitter().convert(listing.stdout as String);
        if (entries.any((entry) => !isSafeScrcpyEntry(entry))) {
          throw StateError('发行包路径无效');
        }
        final unpack = await runProcess('/usr/bin/tar', [
          '-xzf',
          archive.path,
          '-C',
          extraction.path,
        ], timeout: const Duration(minutes: 2));
        if (unpack.exitCode != 0) throw StateError('解压失败：${unpack.stderr}');
      }
      final executables = await extraction
          .list(recursive: true, followLinks: false)
          .where(
            (entity) =>
                entity is File &&
                entity.uri.pathSegments.last ==
                    (Platform.isWindows ? 'scrcpy.exe' : 'scrcpy'),
          )
          .toList();
      if (executables.length != 1) throw StateError('发行包缺少 scrcpy 可执行文件');
      final relative = executables.single.path.substring(
        extraction.path.length + 1,
      );
      final target = await _directory;
      await File('${extraction.path}/executable').writeAsString(relative);
      await File('${extraction.path}/version').writeAsString(version);
      if (await target.exists()) await target.delete(recursive: true);
      await extraction.rename(target.path);
      try {
        await downloadDirectory.delete(recursive: true);
      } on FileSystemException {
        // The install is valid even if an OS lock delays cache cleanup.
      }
    } catch (error) {
      throw ScrcpyInstallException(progress ?? '安装 scrcpy', error);
    } finally {
      client.close(force: true);
      try {
        if (temp != null && await temp.exists()) {
          await temp.delete(recursive: true);
        }
      } on FileSystemException {
        // Cleanup is best-effort; keep the original installation result.
      } finally {
        installing = false;
        progress = null;
        downloadReceived = 0;
        downloadTotal = null;
        onChange();
      }
    }
  }

  Future<void> start(
    String serial,
    String adbPath, {
    void Function()? onExit,
  }) async {
    if (_process != null) throw StateError('投屏正在运行');
    final binary = await executable;
    if (binary == null) throw StateError('scrcpy 尚未安装');
    final process = await Process.start(
      binary.path,
      ['-s', serial],
      environment: {'ADB': adbPath},
      includeParentEnvironment: true,
    );
    _process = process;
    runningSerial = serial;
    final exitCompleter = Completer<void>();
    final stderrTail = StringBuffer();
    unawaited(process.stdout.drain<void>());
    unawaited(_drainTail(process.stderr, stderrTail));
    process.exitCode.then((_) {
      if (!exitCompleter.isCompleted) exitCompleter.complete();
      if (_process == process) {
        _process = null;
        runningSerial = null;
        onExit?.call();
      }
    });

    final activation = await Future.any<ScrcpyWindowActivation?>([
      activateScrcpyWindow(process.pid),
      exitCompleter.future.then((_) => null),
    ]);
    if (activation == null ||
        exitCompleter.isCompleted ||
        _process != process) {
      throw StateError(_startupFailure(stderrTail));
    }
    if (activation == ScrcpyWindowActivation.unavailable) {
      // Unit-test/non-native runners cannot observe a scrcpy window. Keep a
      // bounded liveness check so a fake binary that exits is still detected.
      final exited = await Future.any<bool>([
        exitCompleter.future.then((_) => true),
        Future<bool>.delayed(const Duration(seconds: 5), () => false),
      ]);
      if (exited || _process != process) {
        throw StateError(_startupFailure(stderrTail));
      }
      return;
    }
    if (activation == ScrcpyWindowActivation.exited ||
        activation == ScrcpyWindowActivation.timeout ||
        exitCompleter.isCompleted ||
        _process != process) {
      _abortStartup(process);
      throw StateError(_startupFailure(stderrTail));
    }
  }

  Future<void> _drainTail(Stream<List<int>> stream, StringBuffer tail) async {
    await for (final chunk in stream.transform(
      const Utf8Decoder(allowMalformed: true),
    )) {
      if (tail.length >= 4096) continue;
      final remaining = 4096 - tail.length;
      tail.write(
        chunk.length > remaining ? chunk.substring(0, remaining) : chunk,
      );
    }
  }

  String _startupFailure(StringBuffer stderrTail) {
    final detail = stderrTail.toString().trim();
    return detail.isEmpty ? 'scrcpy 启动失败，请检查设备授权及系统权限' : 'scrcpy 启动失败：$detail';
  }

  void _abortStartup(Process process) {
    if (_process == process) {
      _process = null;
      runningSerial = null;
    }
    process.kill();
  }

  Future<void> stop() async {
    final process = _process;
    _process = null;
    runningSerial = null;
    if (process == null) return;
    process.kill();
    try {
      await process.exitCode.timeout(const Duration(seconds: 3));
    } catch (_) {
      process.kill(ProcessSignal.sigkill);
    }
  }
}

String macScrcpyPlatform(String architecture) => switch (architecture) {
  'arm64' => 'macos-aarch64',
  'x86_64' => 'macos-x86_64',
  _ => throw StateError('不支持的处理器架构：$architecture'),
};

bool isSafeScrcpyEntry(String entry) {
  final normalized = entry.replaceAll('\\', '/');
  return normalized.isNotEmpty &&
      !normalized.startsWith('/') &&
      !normalized.contains(':') &&
      !normalized.split('/').any((part) => part.trimRight() == '..');
}

// Keep the DLLs and server alongside scrcpy.exe. Only unpack verified archives
// into a fresh staging directory, never over an existing installation.
Future<void> extractWindowsScrcpy(File archive, Directory destination) async {
  final input = InputFileStream(archive.path);
  try {
    final files = ZipDecoder().decodeStream(
      input,
      verify: true,
      throwOnError: true,
    );
    if (files.any(
      (file) => file.isSymbolicLink || !isSafeScrcpyEntry(file.name),
    )) {
      throw StateError('发行包路径无效');
    }
    await extractArchiveToDisk(
      files,
      destination.path,
      throwOnError: true,
      maxSize: 512 << 20,
    );
  } finally {
    input.closeSync();
  }
}
