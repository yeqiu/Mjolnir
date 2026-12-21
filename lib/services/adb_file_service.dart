import 'dart:io';

import 'mjolnir_workspace.dart';
import 'process_runner.dart';

class AndroidFileEntry {
  const AndroidFileEntry({
    required this.name,
    required this.path,
    required this.isDirectory,
    required this.size,
    required this.modified,
  });

  final String name;
  final String path;
  final bool isDirectory;
  final int size;
  final DateTime modified;
}

class AdbFileService {
  AdbFileService({required this.adbPath, required this.serial});

  final String adbPath;
  final String serial;
  static const String rootPath = '/storage/emulated/0';

  String _quote(String value) => "'${value.replaceAll("'", "'\\''")}'";

  Future<ProcessResult> _run(
    List<String> arguments, {
    bool check = true,
    Duration timeout = const Duration(minutes: 5),
  }) async {
    final result = await runProcess(adbPath, [
      '-s',
      serial,
      ...arguments,
    ], timeout: timeout);
    if (check && result.exitCode != 0) {
      final message = '${result.stderr}'.trim();
      throw StateError(message.isEmpty ? 'ADB 命令执行失败' : message);
    }
    return result;
  }

  Future<String> _shell(
    String command, {
    bool check = true,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final result = await _run(
      ['shell', command],
      check: check,
      timeout: timeout,
    );
    return '${result.stdout}'.trim();
  }

  String normalizePath(String input) {
    final cleaned = input.replaceAll(RegExp(r'/+'), '/');
    if (cleaned != rootPath && !cleaned.startsWith('$rootPath/')) {
      throw const FormatException('路径不属于手机共享存储');
    }
    final relative = cleaned == rootPath
        ? const <String>[]
        : cleaned.substring(rootPath.length + 1).split('/');
    if (relative.any(
      (segment) =>
          segment.isEmpty ||
          segment == '.' ||
          segment == '..' ||
          segment.contains('\x00'),
    )) {
      throw const FormatException('路径无效');
    }
    return relative.isEmpty ? rootPath : '$rootPath/${relative.join('/')}';
  }

  String validateName(String name) {
    final value = name.trim();
    if (value.isEmpty ||
        value == '.' ||
        value == '..' ||
        value.contains('/') ||
        value.contains(r'\') ||
        value.contains('\x00')) {
      throw const FormatException('名称无效');
    }
    return value;
  }

  String parentOf(String path) {
    final normalized = normalizePath(path);
    if (normalized == rootPath) return rootPath;
    return normalized.substring(0, normalized.lastIndexOf('/'));
  }

  Future<List<AndroidFileEntry>> listDirectory(String directory) async {
    final path = normalizePath(directory);
    final command =
        'find ${_quote(path)} -mindepth 1 -maxdepth 1 -exec stat -c "%F|%s|%Y|%n" {}';
    String output;
    try {
      // Batch stat calls instead of starting one process per entry.
      output = await _shell('$command +');
    } catch (_) {
      // Older Android find implementations may not support batching.
      output = await _shell('$command ${String.fromCharCode(92)};');
    }
    final entries = <AndroidFileEntry>[];
    for (final line in output.split('\n')) {
      if (line.trim().isEmpty) continue;
      final fields = line.split('|');
      if (fields.length < 4) continue;
      final type = fields[0];
      if (type != 'directory' && type != 'regular file') continue;
      final child = fields.sublist(3).join('|');
      final prefix = '$path/';
      if (!child.startsWith(prefix)) continue;
      final relativeStart = path.length + (path.endsWith('/') ? 0 : 1);
      if (child.length <= relativeStart) continue;
      final name = child.substring(relativeStart);
      if (name.isEmpty || name.contains('/') || name.startsWith('.')) continue;
      final size = int.tryParse(fields[1]) ?? 0;
      final seconds = int.tryParse(fields[2]) ?? 0;
      entries.add(
        AndroidFileEntry(
          name: name,
          path: child,
          isDirectory: type == 'directory',
          size: size,
          modified: DateTime.fromMillisecondsSinceEpoch(seconds * 1000),
        ),
      );
    }
    entries.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return entries;
  }

  Future<void> createDirectory(String parent, String name) async {
    final directory = normalizePath(parent);
    final safeName = validateName(name);
    final target = '$directory/$safeName';
    await _ensureMissing(target);
    await _shell('mkdir ${_quote(target)}');
  }

  Future<void> rename(String remotePath, String newName) async {
    final source = normalizePath(remotePath);
    if (source == rootPath) throw const FormatException('不能重命名根目录');
    final safeName = validateName(newName);
    final target = '${parentOf(source)}/$safeName';
    if (target == source) return;
    await _ensureMissing(target);
    await _shell('mv ${_quote(source)} ${_quote(target)}');
  }

  Future<void> delete(String remotePath) async {
    final path = normalizePath(remotePath);
    if (path == rootPath) throw const FormatException('不能删除根目录');
    await _shell('rm -rf ${_quote(path)}');
  }

  Future<void> _ensureMissing(String path) async {
    final exists = await _shell(
      'test -e ${_quote(path)} && echo yes',
      check: false,
    );
    if (exists.trim() == 'yes') {
      throw StateError('目标已存在');
    }
  }

  Future<void> upload(File localFile, String remoteDirectory) async {
    if (!await localFile.exists()) {
      throw FileSystemException('本地文件不存在', localFile.path);
    }
    final directory = normalizePath(remoteDirectory);
    final name = validateName(localFile.uri.pathSegments.last);
    final target = '$directory/$name';
    final result = await _run([
      'push',
      localFile.path,
      target,
    ], timeout: const Duration(minutes: 30));
    final output = '${result.stdout}'.toLowerCase();
    if (output.contains('failed') || output.contains('error')) {
      throw StateError('上传失败：${result.stdout}');
    }
  }

  Future<void> uploadDirectory(
    Directory localDirectory,
    String remoteDirectory,
  ) async {
    if (!await localDirectory.exists()) {
      throw FileSystemException('本地目录不存在', localDirectory.path);
    }
    final directory = normalizePath(remoteDirectory);
    final name = validateName(
      localDirectory.path.split(Platform.pathSeparator).last,
    );
    final target = '$directory/$name';
    final result = await _run([
      'push',
      localDirectory.path,
      target,
    ], timeout: const Duration(minutes: 30));
    final output = '${result.stdout}'.toLowerCase();
    if (output.contains('failed') || output.contains('error')) {
      throw StateError('上传文件夹失败：${result.stdout}');
    }
  }

  Future<File> download(String remotePath, Directory destination) async {
    final source = normalizePath(remotePath);
    if (source == rootPath) throw const FormatException('不能下载根目录');
    await destination.create(recursive: true);
    final name = source.substring(source.lastIndexOf('/') + 1);
    final staging = await destination.createTemp('.mjolnir_pull_');
    final temporary = File('${staging.path}${Platform.pathSeparator}$name');
    try {
      final result = await _run(
        ['pull', source, temporary.path],
        check: false,
        timeout: const Duration(minutes: 30),
      );
      if (result.exitCode != 0 || !await temporary.exists()) {
        final error = '${result.stderr}'.trim();
        final stdout = '${result.stdout}'.trim();
        throw StateError(
          '下载失败：${error.isNotEmpty
              ? error
              : stdout.isEmpty
              ? 'ADB pull 返回 ${result.exitCode}'
              : stdout}',
        );
      }
      final target = uniqueLocalFile(destination, name);
      return temporary.renameSync(target.path);
    } finally {
      await staging.delete(recursive: true);
    }
  }

  Future<Directory> copyDirectoryToComputer(
    String remotePath,
    Directory destination,
  ) async {
    final source = normalizePath(remotePath);
    if (source == rootPath) throw const FormatException('不能复制根目录');
    await destination.create(recursive: true);
    final name = source.substring(source.lastIndexOf('/') + 1);
    final staging = await destination.createTemp('.mjolnir_pull_');
    try {
      final result = await _run(
        ['pull', source, staging.path],
        check: false,
        timeout: const Duration(minutes: 30),
      );
      final pulled = Directory('${staging.path}${Platform.pathSeparator}$name');
      if (result.exitCode != 0 || !await pulled.exists()) {
        final error = '${result.stderr}'.trim();
        final stdout = '${result.stdout}'.trim();
        throw StateError(
          '复制文件夹失败：${error.isNotEmpty
              ? error
              : stdout.isEmpty
              ? 'ADB pull 返回 ${result.exitCode}'
              : stdout}',
        );
      }
      final target = uniqueLocalDirectory(destination, name);
      return pulled.renameSync(target.path);
    } finally {
      if (await staging.exists()) await staging.delete(recursive: true);
    }
  }

  String describePath(String path) {
    final normalized = normalizePath(path);
    if (normalized == rootPath) return 'sdcard';
    return normalized.replaceFirst(rootPath, 'sdcard');
  }
}
