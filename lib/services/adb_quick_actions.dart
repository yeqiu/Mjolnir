import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';

import 'package:archive/archive_io.dart';

import 'mjolnir_workspace.dart';
import 'process_runner.dart';

class AndroidSystemInfo {
  const AndroidSystemInfo({
    required this.manufacturer,
    required this.brand,
    required this.model,
    required this.androidVersion,
    required this.sdk,
    required this.buildDisplay,
  });

  final String manufacturer;
  final String brand;
  final String model;
  final String androidVersion;
  final String sdk;
  final String buildDisplay;
}

class CurrentActivityInfo {
  const CurrentActivityInfo({
    required this.packageName,
    required this.activityName,
    required this.raw,
    this.appName,
    this.iconBytes,
  });

  final String packageName;
  final String activityName;
  final String raw;
  final String? appName;
  final Uint8List? iconBytes;
}

enum InstalledAppKind { nonSystem, system }

class InstalledApp {
  const InstalledApp({
    required this.packageName,
    required this.userId,
    required this.kind,
    this.name,
    this.iconBytes,
  });

  final String packageName;
  final int userId;
  final InstalledAppKind kind;
  final String? name;
  final Uint8List? iconBytes;

  String get displayName => name ?? packageName;
}

class InstalledAppListing {
  const InstalledAppListing(this.apps, {this.packageNamesOnly = false});

  final List<InstalledApp> apps;
  final bool packageNamesOnly;
}

class ForegroundAppRestartResult {
  const ForegroundAppRestartResult({
    required this.packageName,
    required this.component,
    required this.message,
  });

  final String packageName;
  final String component;
  final String message;
}

class ApkExportResult {
  const ApkExportResult({
    required this.file,
    required this.packageName,
    required this.versionName,
    required this.isSplit,
    required this.apkNames,
  });

  final File file;
  final String packageName;
  final String? versionName;
  final bool isSplit;
  final List<String> apkNames;
}

class ScreenRecordingSession {
  ScreenRecordingSession({
    required this.process,
    required this.remotePath,
    required this.pidPath,
    required this.startedAt,
  });

  final Process process;
  final String remotePath;
  final String pidPath;
  final DateTime startedAt;
}

class AdbQuickActions {
  AdbQuickActions({
    required this.adbPath,
    required this.serial,
    required this.workspace,
  });

  final String adbPath;
  final String serial;
  final MjolnirWorkspace workspace;

  Set<String> get _protectedPackages => const {
    'android',
    'com.android.systemui',
    'com.android.settings',
    'com.android.launcher',
    'com.android.launcher3',
    'com.google.android.apps.nexuslauncher',
    'com.miui.home',
    'com.huawei.android.launcher',
    'com.oppo.launcher',
    'com.vivo.launcher',
  };

  String _quote(String value) => "'${value.replaceAll("'", "'\\''")}'";

  String get _safeSerial => serial.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');

  Future<ProcessResult> _run(
    List<String> arguments, {
    bool check = true,
    Duration timeout = const Duration(seconds: 30),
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

  Future<File> saveScreenshot() async {
    await workspace.screenshots.create(recursive: true);
    final stamp = timestampForFile(DateTime.now());
    final file = uniqueLocalFile(
      workspace.screenshots,
      'screenshot_${_safeSerial}_$stamp.png',
    );
    final process = await Process.start(adbPath, [
      '-s',
      serial,
      'exec-out',
      'screencap',
      '-p',
    ]);
    final errorsFuture = process.stderr.transform(utf8.decoder).join();
    final sink = file.openWrite();
    var timedOut = false;
    final watchdog = Timer(const Duration(seconds: 30), () {
      timedOut = true;
      process.kill();
    });
    var closed = false;
    try {
      await sink.addStream(process.stdout);
      await sink.close();
      closed = true;
      final exitCode = await process.exitCode;
      final errors = await errorsFuture;
      if (timedOut) throw StateError('截图超时');
      if (exitCode != 0 || !await file.exists() || await file.length() < 8) {
        if (await file.exists()) await file.delete();
        throw StateError(
          '截图失败${errors.trim().isEmpty ? '' : '：${errors.trim()}'}',
        );
      }
      return file;
    } finally {
      watchdog.cancel();
      if (!closed) {
        try {
          await sink.close();
        } catch (_) {}
      }
      if (!timedOut) process.kill();
      if (timedOut && await file.exists()) {
        try {
          await file.delete();
        } catch (_) {}
      }
    }
  }

  Future<AndroidSystemInfo> getSystemInfo() async {
    Future<String> prop(String name) => _shell('getprop $name');
    final values = await Future.wait([
      prop('ro.product.manufacturer'),
      prop('ro.product.brand'),
      prop('ro.product.model'),
      prop('ro.build.version.release'),
      prop('ro.build.version.sdk'),
      prop('ro.build.display.id'),
    ]);
    return AndroidSystemInfo(
      manufacturer: values[0],
      brand: values[1],
      model: values[2],
      androidVersion: values[3],
      sdk: values[4],
      buildDisplay: values[5],
    );
  }

  Future<CurrentActivityInfo> getCurrentActivity({
    bool includePresentation = true,
  }) async {
    final component = RegExp(
      r'(?:ActivityRecord|Window)\{[^}]*\su(\d+)(?:a\d+)?\s+([^/\s]+)/([^\s}]+)',
    );
    var raw = await _shell(
      "dumpsys activity activities | grep -E 'ResumedActivity|topResumedActivity|mFocusedApp' | head -12",
      check: false,
    );
    final lines = raw.split('\n');
    RegExpMatch? pick(String marker, Iterable<String> lines) => lines
        .where((line) => line.contains(marker))
        .map(component.firstMatch)
        .nonNulls
        .firstOrNull;
    var match =
        pick('topResumedActivity', lines) ??
        pick('ResumedActivity', lines) ??
        pick('mFocusedApp', lines);
    if (match == null) {
      raw = await _shell(
        "dumpsys window | grep -E 'mCurrentFocus|mFocusedApp' | head -12",
        check: false,
      );
      final windowLines = raw.split('\n');
      match =
          pick('mCurrentFocus', windowLines) ??
          pick('mFocusedApp', windowLines);
    }
    if (match == null) throw StateError('无法获取当前 Activity');
    final userId = match.group(1)!;
    final packageName = match.group(2)!;
    final activity = match.group(3)!;
    final presentation = includePresentation
        ? await _loadAppPresentation(packageName, userId)
        : null;
    return CurrentActivityInfo(
      packageName: packageName,
      activityName: activity.startsWith('.')
          ? '$packageName$activity'
          : activity,
      raw: raw,
      appName: presentation?.$1,
      iconBytes: presentation?.$2,
    );
  }

  Future<(String?, Uint8List?)?> _loadAppPresentation(
    String packageName,
    String userId,
  ) async {
    try {
      final raw = await _runAppPresentation([packageName, userId]);
      const prefix = 'MJOLNIR_APP ';
      final line = const LineSplitter()
          .convert(raw)
          .firstWhere((line) => line.startsWith(prefix));
      final data = _decodeAppPresentation(line.substring(prefix.length));
      return (_label(data), _icon(data));
    } catch (_) {
      // Some devices restrict shell resource loading. The component remains useful.
      return null;
    }
  }

  Future<String> _runAppPresentation(
    List<String> args, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    Directory? directory;
    String? uploadedPath;
    try {
      final asset = await rootBundle.load(
        'assets/platform_tools/app_presentation.dex',
      );
      directory = await Directory.systemTemp.createTemp('mjolnir-app-');
      final dex = File('${directory.path}/app_presentation.dex');
      await dex.writeAsBytes(
        asset.buffer.asUint8List(asset.offsetInBytes, asset.lengthInBytes),
      );
      final random = Random.secure();
      final token = List.generate(
        16,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      uploadedPath = '/data/local/tmp/mjolnir-app-$token.dex';
      await _run([
        'push',
        dex.path,
        uploadedPath,
      ], timeout: const Duration(seconds: 8));
      final path = _quote(uploadedPath);
      return await _shell(
        'chmod 444 $path && CLASSPATH=$path app_process /system/bin '
        'com.yeqiu.mjolnir.shell.AppPresentation ${args.map(_quote).join(' ')}',
        timeout: timeout,
      );
    } finally {
      if (uploadedPath != null) {
        try {
          await _shell(
            'rm ${_quote(uploadedPath)}',
            check: false,
            timeout: const Duration(seconds: 2),
          );
        } catch (_) {}
      }
      try {
        await directory?.delete(recursive: true);
      } catch (_) {}
    }
  }

  Map<String, dynamic> _decodeAppPresentation(String encoded) =>
      jsonDecode(utf8.decode(base64Decode(encoded))) as Map<String, dynamic>;

  String? _label(Map<String, dynamic> data) {
    final label = (data['name'] as String?)?.trim();
    return label?.isNotEmpty == true ? label : null;
  }

  Uint8List? _icon(Map<String, dynamic> data) {
    final image = data['icon'];
    return image is String ? base64Decode(image) : null;
  }

  Future<int> _currentAndroidUser() async {
    final user = int.tryParse(await _shell('am get-current-user'));
    if (user == null || user < 0) throw StateError('无法确认当前 Android 用户');
    return user;
  }

  static final _packagePattern = RegExp(
    r'^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)*$',
  );

  void _validatePackageName(String packageName) {
    if (!_packagePattern.hasMatch(packageName)) {
      throw const FormatException('无效的应用包名');
    }
  }

  Future<InstalledAppListing> listInstalledApps(InstalledAppKind kind) async {
    final user = await _currentAndroidUser();
    final isSystem = kind == InstalledAppKind.system;
    final apps = <String, InstalledApp>{};
    var namesOnly = false;
    try {
      final raw = await _runAppPresentation([
        '--list',
        '$user',
        isSystem ? 'system' : 'nonSystem',
      ], timeout: const Duration(seconds: 45));
      final lines = const LineSplitter().convert(raw);
      if (!lines.contains('MJOLNIR_LIST_END')) {
        throw const FormatException('应用列表不完整');
      }
      const prefix = 'MJOLNIR_LIST ';
      for (final line in lines.where((line) => line.startsWith(prefix))) {
        final data = _decodeAppPresentation(line.substring(prefix.length));
        final package = data['package'];
        if (package is! String || !_packagePattern.hasMatch(package)) continue;
        apps[package] = InstalledApp(
          packageName: package,
          userId: user,
          kind: kind,
          name: _label(data),
          iconBytes: _icon(data),
        );
      }
    } catch (_) {
      // Keep package-level actions available on OEM builds that block the helper.
      namesOnly = true;
      apps.clear();
      final raw = await _shell(
        'pm list packages ${isSystem ? '-s' : '-3'} --user $user',
      );
      for (final line in const LineSplitter().convert(raw)) {
        if (!line.startsWith('package:')) continue;
        final package = line.substring('package:'.length).trim();
        if (!_packagePattern.hasMatch(package)) continue;
        apps[package] = InstalledApp(
          packageName: package,
          userId: user,
          kind: kind,
        );
      }
    }
    final sorted = apps.values.toList()
      ..sort((a, b) {
        final nameOrder = a.displayName.toLowerCase().compareTo(
          b.displayName.toLowerCase(),
        );
        return nameOrder == 0
            ? a.packageName.compareTo(b.packageName)
            : nameOrder;
      });
    return InstalledAppListing(sorted, packageNamesOnly: namesOnly);
  }

  Future<void> clearInstalledAppCache(InstalledApp app) async {
    final package = app.packageName;
    _validatePackageName(package);
    // Some Android builds print usage and return a nonzero status for help.
    final help = await _run(['shell', 'cmd package help'], check: false);
    final usage = '${help.stdout}\n${help.stderr}';
    if (!RegExp(
      r'^\s*clear\b[^\r\n]*--cache-only\b',
      multiLine: true,
    ).hasMatch(usage)) {
      throw StateError('此设备无法通过 ADB 单独清除缓存，请在手机的应用设置里操作');
    }
    final result = await _run([
      'shell',
      'cmd package clear --user ${app.userId} --cache-only ${_quote(package)}',
    ], check: false);
    _requirePackageSuccess(result, '清除缓存');
  }

  Future<void> uninstallInstalledApp(InstalledApp app) async {
    if (app.kind == InstalledAppKind.system) {
      throw StateError('不允许卸载系统应用');
    }
    await _uninstallPackage(app.packageName, userId: app.userId);
  }

  void _requirePackageSuccess(ProcessResult result, String action) {
    final output = '${result.stdout}\n${result.stderr}'.trim();
    if (result.exitCode == 0 &&
        const LineSplitter()
            .convert(output)
            .any((line) => line.trim() == 'Success')) {
      return;
    }
    throw StateError(
      output.isEmpty
          ? '$action失败（ADB 返回 ${result.exitCode}）'
          : '$action失败：$output',
    );
  }

  Future<ScreenRecordingSession> startScreenRecording() async {
    final stamp = timestampForFile(DateTime.now());
    final remotePath =
        '/data/local/tmp/mjolnir_record_${_safeSerial}_$stamp.mp4';
    final pidPath = '/data/local/tmp/mjolnir_record_${_safeSerial}_$stamp.pid';
    // Record the remote screenrecord PID in a per-session file so stopping one
    // recording never terminates unrelated screenrecord processes on the phone.
    final command =
        'echo \$\$ > ${_quote(pidPath)}; '
        'exec screenrecord --time-limit 180 ${_quote(remotePath)}';
    final process = await Process.start(adbPath, [
      '-s',
      serial,
      'shell',
      command,
    ]);
    unawaited(process.stdout.drain<void>());
    unawaited(process.stderr.drain<void>());
    var exited = false;
    int? exitCode;
    unawaited(
      process.exitCode.then((value) {
        exited = true;
        exitCode = value;
      }),
    );
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (exited && exitCode != 0) {
      throw StateError('录屏启动失败，请检查设备是否支持 screenrecord');
    }
    return ScreenRecordingSession(
      process: process,
      remotePath: remotePath,
      pidPath: pidPath,
      startedAt: DateTime.now(),
    );
  }

  Future<void> _signalRecording(
    int? pid,
    String remotePath, {
    bool force = false,
  }) async {
    final signal = force ? '-9' : '-INT';
    if (pid != null && pid > 1) {
      await _shell('kill $signal $pid 2>/dev/null', check: false);
      return;
    }
    // Fallback for a device where the PID file was not written yet: restrict
    // the match to this session's unique remote filename.
    await _shell(
      'pkill $signal -f ${_quote(remotePath)} 2>/dev/null',
      check: false,
    );
  }

  Future<File> stopScreenRecording(ScreenRecordingSession session) async {
    final pidText = await _shell(
      'cat ${_quote(session.pidPath)} 2>/dev/null',
      check: false,
    );
    final pid = int.tryParse(pidText.trim());
    try {
      await _signalRecording(pid, session.remotePath);
    } catch (_) {
      // Continue with local process cancellation and remote cleanup below.
    }
    try {
      await session.process.exitCode.timeout(const Duration(seconds: 5));
    } catch (_) {
      try {
        await _signalRecording(pid, session.remotePath, force: true);
      } catch (_) {}
      session.process.kill(ProcessSignal.sigkill);
    }
    return finalizeRecording(session.remotePath, pidPath: session.pidPath);
  }

  Future<File> finalizeRecording(String remotePath, {String? pidPath}) async {
    if (!remotePath.startsWith('/data/local/tmp/mjolnir_record_') ||
        (pidPath != null &&
            !pidPath.startsWith('/data/local/tmp/mjolnir_record_'))) {
      throw const FormatException('录屏文件路径无效');
    }
    await workspace.recordings.create(recursive: true);
    final stamp = timestampForFile(DateTime.now());
    final target = uniqueLocalFile(
      workspace.recordings,
      'recording_${_safeSerial}_$stamp.mp4',
    );
    try {
      final result = await _run(
        ['pull', remotePath, target.path],
        check: false,
        timeout: const Duration(minutes: 10),
      );
      final output = '${result.stdout}'.trim();
      final error = '${result.stderr}'.trim();
      if (result.exitCode != 0 || !await target.exists()) {
        if (await target.exists()) await target.delete();
        throw StateError(
          '保存录屏失败：${error.isNotEmpty
              ? error
              : output.isNotEmpty
              ? output
              : 'ADB pull 返回 ${result.exitCode}'}',
        );
      }
      return target;
    } finally {
      try {
        await _shell(
          'rm -f ${_quote(remotePath)}${pidPath == null ? '' : ' ${_quote(pidPath)}'}',
          check: false,
          timeout: const Duration(seconds: 5),
        );
      } catch (_) {
        // Best-effort cleanup must not mask the recording result or error.
      }
    }
  }

  Future<ForegroundAppRestartResult> clearDataAndRestart(
    CurrentActivityInfo activity,
  ) async {
    final packageName = activity.packageName;
    final homePackage = await _homePackage();
    if (_protectedPackages.contains(packageName) ||
        packageName == homePackage) {
      throw StateError('当前界面属于系统或桌面，不能执行缓存清理');
    }
    final component = await _resolveLauncherComponent(packageName);
    if (component == null) {
      throw StateError('当前应用没有可分派启动入口，无法安全重启');
    }
    final clear = await _shell('pm clear ${_quote(packageName)}', check: false);
    if (!clear.toLowerCase().contains('success')) {
      throw StateError('清理应用数据失败：$clear');
    }
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final start = await _shell(
      'am start -n ${_quote(component)}',
      check: false,
    );
    if (start.toLowerCase().contains('error') ||
        start.toLowerCase().contains('does not exist')) {
      final fallback = await _shell(
        'monkey -p ${_quote(packageName)} -c android.intent.category.LAUNCHER 1',
        check: false,
      );
      if (fallback.toLowerCase().contains('no activities found') ||
          fallback.toLowerCase().contains('aborted')) {
        throw StateError('应用数据已清理，但重启应用失败：$start\n$fallback');
      }
      return ForegroundAppRestartResult(
        packageName: packageName,
        component: component,
        message: fallback,
      );
    }
    return ForegroundAppRestartResult(
      packageName: packageName,
      component: component,
      message: start,
    );
  }

  Future<void> uninstallApp(CurrentActivityInfo activity) =>
      _uninstallPackage(activity.packageName);

  bool isProtectedApp(String packageName) =>
      _protectedPackages.contains(packageName);

  Future<void> _uninstallPackage(String packageName, {int? userId}) async {
    _validatePackageName(packageName);
    if (isProtectedApp(packageName) ||
        packageName == await _homePackage(userId: userId)) {
      throw StateError('不能卸载系统桌面、SystemUI 或设置等受保护应用');
    }
    // Recheck the device rather than trusting a cached row or foreground app.
    final user = userId ?? await _currentAndroidUser();
    final packages = await _shell(
      'pm list packages -3 --user $user ${_quote(packageName)}',
    );
    if (!const LineSplitter()
        .convert(packages)
        .contains('package:$packageName')) {
      throw StateError('不允许卸载系统应用或无法确认属于非系统应用的包');
    }
    final result = await _run(
      userId == null
          ? ['uninstall', packageName]
          : ['shell', 'pm uninstall --user $userId ${_quote(packageName)}'],
      check: false,
      timeout: const Duration(minutes: 3),
    );
    _requirePackageSuccess(result, '卸载');
  }

  Future<String> installApkFiles(List<File> files) async {
    if (files.isEmpty) {
      throw StateError('请选择要安装的 APK 文件');
    }
    for (final file in files) {
      if (!await file.exists()) {
        throw StateError('APK 文件不存在：${file.path}');
      }
      if (!file.path.toLowerCase().endsWith('.apk')) {
        throw StateError('仅支持安装 .apk 文件：${_fileName(file.path)}');
      }
    }
    final arguments = files.length == 1
        ? ['install', files.single.path]
        : ['install-multiple', ...files.map((file) => file.path)];
    final result = await _run(
      arguments,
      check: false,
      timeout: files.length == 1
          ? const Duration(minutes: 5)
          : const Duration(minutes: 10),
    );
    final output = [
      '${result.stdout}'.trim(),
      '${result.stderr}'.trim(),
    ].where((value) => value.isNotEmpty).join('\n');
    if (result.exitCode == 0 && output.toLowerCase().contains('success')) {
      return files.length == 1 ? 'APK 已安装' : '已安装 ${files.length} 个 APK';
    }
    throw StateError(_friendlyInstallError(output, result.exitCode));
  }

  String _fileName(String path) {
    final normalized = path.replaceAll('\\', '/');
    return normalized.substring(normalized.lastIndexOf('/') + 1);
  }

  String _friendlyInstallError(String output, int exitCode) {
    final raw = output.trim();
    final upper = raw.toUpperCase();
    if (upper.contains('DEVICE OFFLINE') ||
        upper.contains('NO DEVICES/EMULATORS FOUND') ||
        upper.contains('DEVICE NOT FOUND')) {
      return '手机连接已断开，请重新连接后重试';
    }
    final code = RegExp(r'INSTALL_[A-Z0-9_]+').firstMatch(upper)?.group(0);
    switch (code) {
      case 'INSTALL_FAILED_ALREADY_EXISTS':
        return '设备上已经安装了该应用，未覆盖安装';
      case 'INSTALL_FAILED_VERSION_DOWNGRADE':
        return '设备上已安装更高版本，不能降级安装';
      case 'INSTALL_FAILED_UPDATE_INCOMPATIBLE':
        return '设备上已安装相同包名但签名不同的应用，请先卸载旧版本';
      case 'INSTALL_FAILED_INSUFFICIENT_STORAGE':
        return '手机存储空间不足';
      case 'INSTALL_FAILED_INVALID_APK':
      case 'INSTALL_PARSE_FAILED_NOT_APK':
      case 'INSTALL_PARSE_FAILED_NO_CERTIFICATES':
        return 'APK 文件无效、损坏或签名不正确';
      case 'INSTALL_FAILED_NO_MATCHING_ABIS':
        return '分包安装包不包含目标手机支持的 CPU 架构，可能与导出设备配置不兼容';
      case 'INSTALL_FAILED_MISSING_SPLIT':
        return '分包安装包缺少目标手机所需的 APK，可能与目标设备配置不兼容';
      case 'INSTALL_FAILED_OLDER_SDK':
        return '手机 Android 版本低于 APK 的最低要求';
      case 'INSTALL_FAILED_USER_RESTRICTED':
        return '手机系统限制了安装，请检查“USB 安装”或未知来源权限';
      case 'INSTALL_FAILED_TEST_ONLY':
        return '这是 test-only APK，当前系统拒绝安装';
      case 'INSTALL_FAILED_ABORTED':
      case 'INSTALL_CANCELED_BY_USER':
        return '安装被取消';
      case 'INSTALL_FAILED_VERIFICATION_FAILURE':
      case 'INSTALL_FAILED_VERIFICATION_TIMEOUT':
        return '系统安装验证失败或超时';
      case 'INSTALL_FAILED_CONFLICTING_PROVIDER':
        return '应用与已安装应用存在 ContentProvider 冲突';
      case 'INSTALL_FAILED_MISSING_SHARED_LIBRARY':
        return '缺少应用所需的系统共享库';
      case 'INSTALL_FAILED_DUPLICATE_PERMISSION':
        return '应用声明的权限与已有应用冲突';
      default:
        if (raw.isNotEmpty) return raw;
        return '安装失败（ADB 返回 $exitCode）';
    }
  }

  Future<ApkExportResult> exportCurrentApk(CurrentActivityInfo activity) =>
      exportPackageApk(activity.packageName);

  Future<ApkExportResult> exportPackageApk(
    String packageName, {
    int? userId,
  }) async {
    _validatePackageName(packageName);
    await workspace.fromAndroid.create(recursive: true);
    final rawPaths = await _shell(
      'pm path ${userId == null ? '' : '--user $userId '}${_quote(packageName)}',
      check: false,
    );
    final remotePaths = rawPaths
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.startsWith('package:'))
        .map((line) => line.substring('package:'.length))
        .where((line) => line.isNotEmpty)
        .toList();
    if (remotePaths.isEmpty) {
      throw StateError('无法获取应用的 APK 安装路径');
    }

    final versionInfo = await _packageVersion(packageName);
    final versionName = versionInfo.$1;
    final versionCode = versionInfo.$2;
    final tempDirectory = await workspace.fromAndroid.createTemp(
      '.mjolnir_apk_export_',
    );
    final apkNames = <String>[];
    final pulledFiles = <File>[];
    try {
      for (var index = 0; index < remotePaths.length; index++) {
        final remote = remotePaths[index];
        var name = remote.substring(remote.lastIndexOf('/') + 1);
        if (name.isEmpty) name = 'apk_${index + 1}.apk';
        if (apkNames.contains(name)) {
          name = '${index + 1}_$name';
        }
        final local = File(
          '${tempDirectory.path}${Platform.pathSeparator}$name',
        );
        final pulled = await _run(
          ['pull', remote, local.path],
          check: false,
          timeout: const Duration(minutes: 30),
        );
        if (pulled.exitCode != 0 || !await local.exists()) {
          final error = '${pulled.stderr}'.trim();
          final stdout = '${pulled.stdout}'.trim();
          throw StateError(
            '导出 APK 失败：${error.isNotEmpty
                ? error
                : stdout.isNotEmpty
                ? stdout
                : 'ADB pull 返回 ${pulled.exitCode}'}',
          );
        }
        final valid = await _validateApkFile(local);
        if (!valid) {
          throw StateError('导出的 APK 文件校验失败：$name（文件不完整或不是有效 APK）');
        }
        apkNames.add(name);
        pulledFiles.add(local);
      }

      final safeVersion = (versionName ?? '').replaceAll(
        RegExp(r'[^A-Za-z0-9._-]'),
        '_',
      );
      final baseName = safeVersion.isEmpty
          ? packageName
          : '${packageName}_$safeVersion';
      if (pulledFiles.length == 1) {
        final target = uniqueLocalFile(workspace.fromAndroid, '$baseName.apk');
        await pulledFiles.single.rename(target.path);
        return ApkExportResult(
          file: target,
          packageName: packageName,
          versionName: versionName,
          isSplit: false,
          apkNames: apkNames,
        );
      }

      final manifest = File(
        '${tempDirectory.path}${Platform.pathSeparator}manifest.json',
      );
      await manifest.writeAsString(
        const JsonEncoder.withIndent('  ').convert({
          'formatVersion': 1,
          'packageName': packageName,
          'versionName': versionName,
          'versionCode': versionCode,
          'exportedAt': DateTime.now().toIso8601String(),
          'apks': apkNames,
        }),
      );
      final tempArchive = File(
        '${tempDirectory.path}${Platform.pathSeparator}export.zip',
      );
      final encoder = ZipFileEncoder();
      encoder.create(tempArchive.path, level: ZipFileEncoder.store);
      try {
        await encoder.addFile(manifest, 'manifest.json');
        for (var index = 0; index < pulledFiles.length; index++) {
          await encoder.addFile(pulledFiles[index], apkNames[index]);
        }
      } finally {
        await encoder.close();
      }
      final validArchive = await _validateZipFile(
        tempArchive,
        requiredEntries: {'manifest.json', ...apkNames},
      );
      if (!validArchive) {
        await tempArchive.delete();
        throw StateError('分包 APK 归档校验失败');
      }
      final target = uniqueLocalFile(workspace.fromAndroid, '$baseName.zip');
      await tempArchive.rename(target.path);
      return ApkExportResult(
        file: target,
        packageName: packageName,
        versionName: versionName,
        isSplit: true,
        apkNames: apkNames,
      );
    } finally {
      if (await tempDirectory.exists()) {
        await tempDirectory.delete(recursive: true);
      }
    }
  }

  Future<(String?, String?)> _packageVersion(String packageName) async {
    final dump = await _shell(
      'dumpsys package ${_quote(packageName)}',
      check: false,
    );
    final versionName = RegExp(r'versionName=([^\s]+)')
        .firstMatch(dump)
        ?.group(1);
    final versionCode = RegExp(r'versionCode=(\d+)').firstMatch(dump)?.group(1);
    return (versionName, versionCode);
  }

  Future<bool> _validateApkFile(File file) async {
    try {
      final input = InputFileStream(file.path);
      try {
        final archive = ZipDecoder().decodeStream(
          input,
          verify: true,
          throwOnError: true,
        );
        return _verifyDecodedArchive(archive, requireAndroidManifest: true);
      } finally {
        input.closeSync();
      }
    } catch (_) {
      return false;
    }
  }

  Future<bool> _validateZipFile(
    File file, {
    required Set<String> requiredEntries,
  }) async {
    try {
      final input = InputFileStream(file.path);
      try {
        final archive = ZipDecoder().decodeStream(
          input,
          verify: true,
          throwOnError: true,
        );
        return _verifyDecodedArchive(archive, requiredEntries: requiredEntries);
      } finally {
        input.closeSync();
      }
    } catch (_) {
      return false;
    }
  }

  bool _verifyDecodedArchive(
    Archive archive, {
    Set<String> requiredEntries = const {},
    bool requireAndroidManifest = false,
  }) {
    var foundAndroidManifest = false;
    final foundNames = <String>{};
    for (final entry in archive.files) {
      if (entry.isDirectory) continue;
      foundNames.add(entry.name);
      if (entry.name == 'AndroidManifest.xml') {
        foundAndroidManifest = true;
      }
      // Archive 4.x verifies the CRC while decompressing an entry. Reading
      // each entry through its content stream forces that verification for
      // every file instead of checking only the ZIP directory structure.
      final content = entry.getContent();
      if (content == null) return false;
      entry.closeSync();
    }
    if (requireAndroidManifest && !foundAndroidManifest) {
      return false;
    }
    return requiredEntries.every(foundNames.contains);
  }

  Future<String?> _homePackage({int? userId}) async {
    final output = await _shell(
      'cmd package resolve-activity --brief ${userId == null ? '' : '--user $userId '}'
      '-a android.intent.action.MAIN -c android.intent.category.HOME',
      check: false,
    );
    final lines = output
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    if (lines.isEmpty) return null;
    final component = lines.last;
    final slash = component.indexOf('/');
    return slash > 0 ? component.substring(0, slash) : null;
  }

  Future<String?> _resolveLauncherComponent(String packageName) async {
    final output = await _shell(
      'cmd package resolve-activity --brief -a android.intent.action.MAIN -c android.intent.category.LAUNCHER ${_quote(packageName)}',
      check: false,
    );
    final lines = output
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    if (lines.isEmpty) return null;
    final component = lines.last;
    return component.contains('/') ? component : null;
  }
}
