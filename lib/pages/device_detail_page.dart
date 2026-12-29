import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../models/device.dart';
import '../widgets/android_version_avatar.dart';
import '../widgets/current_activity_dialog.dart';
import '../widgets/device_icon_crop_dialog.dart';
import '../widgets/operation_notice.dart';
import '../services/adb_file_service.dart';
import '../services/app_route_tracker.dart';
import '../services/adb_media_service.dart';
import '../services/adb_quick_actions.dart';
import '../services/mjolnir_workspace.dart';
import '../services/transfer_batch.dart';
import 'app_management_view.dart';
import 'media_gallery_view.dart';

String formatFileSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
  return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}

String formatFileTime(DateTime value) {
  String two(int number) => number.toString().padLeft(2, '0');
  return '${value.year}-${two(value.month)}-${two(value.day)} ${two(value.hour)}:${two(value.minute)}';
}

enum _DeviceSection { quickActions, apps, files, gallery }

enum _DeviceAvatarAction { setRemark, changeIcon }

enum _FileEntryAction { copyToComputer, rename, delete }

class DeviceDetailPage extends StatefulWidget {
  const DeviceDetailPage({
    super.key,
    required this.device,
    required this.adbPath,
    required this.workspace,
    this.quickActionButtons,
    this.quickActionStatus,
    this.remark,
    this.onSaveRemark,
    this.customIcon,
    this.onSaveIcon,
  });

  final Device device;
  final String adbPath;
  final MjolnirWorkspace workspace;
  final Widget? quickActionButtons;
  final Widget? quickActionStatus;
  final String? remark;
  final Future<void> Function(String)? onSaveRemark;
  final Uint8List? customIcon;
  final Future<void> Function(Uint8List)? onSaveIcon;

  @override
  State<DeviceDetailPage> createState() => _DeviceDetailPageState();
}

class _DeviceDetailPageState extends State<DeviceDetailPage> {
  late final AdbFileService _fileService;
  late final AdbQuickActions _actions;
  late final AdbMediaService _mediaService;

  var _section = _DeviceSection.quickActions;
  int _packageRevision = 0;
  bool _actionBusy = false;
  bool _editingIcon = false;
  bool _draggingIcon = false;
  ScreenRecordingSession? _recordingSession;

  String _phonePath = AdbFileService.rootPath;
  List<AndroidFileEntry> _entries = const [];
  bool _filesLoaded = false;
  bool _filesLoading = false;
  final _directoryCache = <String, List<AndroidFileEntry>>{};
  int _fileRequest = 0;
  String? _filesError;
  String? _fileOperation;
  double? _fileOperationProgress;
  bool _isDragging = false;
  bool _isDraggingApk = false;
  bool _fileSelectionMode = false;
  final Set<String> _selectedFilePaths = {};

  @override
  void initState() {
    super.initState();
    _fileService = AdbFileService(
      adbPath: widget.adbPath,
      serial: widget.device.serial,
    );
    _actions = AdbQuickActions(
      adbPath: widget.adbPath,
      serial: widget.device.serial,
      workspace: widget.workspace,
    );
    _mediaService = AdbMediaService(
      adbPath: widget.adbPath,
      serial: widget.device.serial,
    );
  }

  @override
  void dispose() {
    final session = _recordingSession;
    _recordingSession = null;
    if (session != null) {
      unawaited(() async {
        try {
          await _actions.stopScreenRecording(session);
        } catch (_) {
          // The page is closing; leave any partial recording in the cache.
        }
      }());
    }
    super.dispose();
  }

  void _notice(String message, {String? directory}) {
    if (mounted) showOperationNotice(context, message, directory: directory);
  }

  void _setFileOperation(String? operation, {double? progress}) {
    if (!mounted) return;
    setState(() {
      _fileOperation = operation;
      _fileOperationProgress = operation == null ? null : progress;
    });
  }

  Future<void> _showSavedFile(String title, File file) =>
      _showSavedPath(title, file.path);

  Future<void> _showSavedPath(
    String title,
    String path, {
    bool isDirectory = false,
  }) async {
    _notice(
      '$title：$path',
      directory: isDirectory ? path : File(path).parent.path,
    );
  }

  Future<void> _showMessage(String title, String message) async {
    _notice('$title：$message');
  }

  Future<void> _runAction(Future<void> Function() work) async {
    if (_actionBusy) return;
    setState(() => _actionBusy = true);
    try {
      await work();
    } catch (error) {
      if (mounted) {
        _notice('操作失败：$error');
      }
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Future<void> _saveScreenshot() async {
    File? file;
    await _runAction(() async {
      file = await _actions.saveScreenshot();
    });
    if (file != null && mounted) {
      await _showSavedFile('截图已保存', file!);
    }
  }

  void _watchRecordingExit(ScreenRecordingSession session) {
    unawaited(
      session.process.exitCode.then((code) async {
        if (!mounted || _recordingSession != session) return;
        _recordingSession = null;
        if (mounted) setState(() => _actionBusy = true);
        File? file;
        try {
          file = await _actions.finalizeRecording(
            session.remotePath,
            pidPath: session.pidPath,
          );
        } catch (error) {
          if (mounted) {
            _notice('保存录屏失败：$error');
          }
        } finally {
          if (mounted) setState(() => _actionBusy = false);
        }
        if (file != null && mounted) {
          await _showSavedFile('录屏已保存', file);
        }
      }),
    );
  }

  Future<void> _toggleRecording() async {
    if (_actionBusy) return;
    final active = _recordingSession;
    if (active != null) {
      _recordingSession = null;
      setState(() => _actionBusy = true);
      File? file;
      try {
        file = await _actions.stopScreenRecording(active);
      } catch (error) {
        if (mounted) {
          _notice('结束录屏失败：$error');
        }
      } finally {
        if (mounted) setState(() => _actionBusy = false);
      }
      if (file != null && mounted) {
        await _showSavedFile('录屏已保存', file);
      }
      return;
    }
    setState(() => _actionBusy = true);
    try {
      final session = await _actions.startScreenRecording();
      if (!mounted) {
        unawaited(_actions.stopScreenRecording(session));
        return;
      }
      setState(() => _recordingSession = session);
      _watchRecordingExit(session);
      _notice('录屏已开始');
    } catch (error) {
      if (mounted) {
        _notice('启动录屏失败：$error');
      }
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Future<void> _showSystemInfo() async {
    AndroidSystemInfo? info;
    await _runAction(() async {
      info = await _actions.getSystemInfo();
    });
    if (info == null || !mounted) return;
    final selected = info!;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Android 系统信息'),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SelectableText('厂商：${selected.manufacturer}'),
              SelectableText('品牌：${selected.brand}'),
              SelectableText('型号：${selected.model}'),
              SelectableText('Android 版本：${selected.androidVersion}'),
              SelectableText('API / SDK：${selected.sdk}'),
              SelectableText('构建版本：${selected.buildDisplay}'),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
    _notice('已获取 Android 系统信息');
  }

  Future<void> _showCurrentActivity() async {
    CurrentActivityInfo? info;
    await _runAction(() async {
      info = await _actions.getCurrentActivity();
    });
    if (info == null || !mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => CurrentActivityDialog(info: info!),
    );
    _notice('已获取当前 Activity');
  }

  Future<void> _clearCurrentAppAndRestart() async {
    CurrentActivityInfo? activity;
    await _runAction(() async {
      activity = await _actions.getCurrentActivity(includePresentation: false);
    });
    if (activity == null || !mounted) return;
    final selectedActivity = activity!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('清除当前应用数据并重启'),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('将清除以下应用的全部数据（包括缓存），然后重新启动：'),
              const SizedBox(height: 12),
              SelectableText(selectedActivity.packageName),
              const SizedBox(height: 6),
              SelectableText(selectedActivity.activityName),
              const SizedBox(height: 12),
              const Text('该操作不可恢复。'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('清除并重启'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    ForegroundAppRestartResult? result;
    await _runAction(() async {
      result = await _actions.clearDataAndRestart(selectedActivity);
    });
    if (result == null || !mounted) return;
    final selectedResult = result!;
    _notice('已清除 ${selectedResult.packageName} 的全部数据并重启');
  }

  Future<void> _uninstallCurrentApp() async {
    CurrentActivityInfo? activity;
    await _runAction(() async {
      activity = await _actions.getCurrentActivity(includePresentation: false);
    });
    if (activity == null || !mounted) return;
    final selectedActivity = activity!;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final colors = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          title: const Text('卸载当前应用'),
          content: SizedBox(
            width: 460,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('将卸载当前前台应用及其全部数据，该操作不可恢复：'),
                const SizedBox(height: 12),
                SelectableText(selectedActivity.packageName),
                const SizedBox(height: 6),
                SelectableText(selectedActivity.activityName),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('取消'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: colors.error,
                foregroundColor: colors.onError,
              ),
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('卸载'),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    var uninstalled = false;
    await _runAction(() async {
      await _actions.uninstallApp(selectedActivity);
      uninstalled = true;
    });
    if (!uninstalled || !mounted) return;
    setState(() => _packageRevision++);
    _notice('已卸载 ${selectedActivity.packageName}');
  }

  Future<void> _exportCurrentApk() async {
    ApkExportResult? result;
    await _runAction(() async {
      final activity = await _actions.getCurrentActivity(
        includePresentation: false,
      );
      result = await _actions.exportCurrentApk(activity);
    });
    if (result == null || !mounted) return;
    showApkExportNotice(context, result!);
  }

  Future<void> _installDroppedApks(List<String> paths) async {
    if (_actionBusy) return;
    if (paths.isEmpty) {
      await _showMessage('安装失败', '未检测到 APK 文件。');
      return;
    }
    final files = <File>[];
    for (final path in paths) {
      final type = await FileSystemEntity.type(path, followLinks: true);
      if (type != FileSystemEntityType.file ||
          !path.toLowerCase().endsWith('.apk')) {
        await _showMessage('安装失败', '仅支持拖入 .apk 文件，ZIP 和其他文件不能安装。');
        return;
      }
      files.add(File(path));
    }
    final names = files.map((file) => file.uri.pathSegments.last).join('\n');
    setState(() => _actionBusy = true);
    var title = '安装完成';
    String message;
    try {
      final result = await _actions.installApkFiles(files);
      if (mounted) setState(() => _packageRevision++);
      message = '$names\n\n$result';
    } catch (error) {
      title = '安装失败';
      message = '$names\n\n$error';
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
    if (!mounted) return;
    await _showMessage(title, message);
  }

  Future<void> _loadFiles({bool announce = false}) async {
    if (!mounted) return;
    final path = _phonePath;
    final request = ++_fileRequest;
    setState(() {
      _entries = _directoryCache[path] ?? const [];
      _filesLoading = true;
      _filesError = null;
    });
    try {
      final entries = await _fileService.listDirectory(path);
      if (!mounted || request != _fileRequest) return;
      setState(() {
        _directoryCache[path] = entries;
        // Retain a bounded number of recently visited directories.
        if (_directoryCache.length > 48) {
          _directoryCache.remove(_directoryCache.keys.first);
        }
        _entries = entries;
        _filesLoaded = true;
        final validPaths = entries.map((entry) => entry.path).toSet();
        _selectedFilePaths.removeWhere((path) => !validPaths.contains(path));
        if (entries.isEmpty) {
          _fileSelectionMode = false;
          _selectedFilePaths.clear();
        }
      });
      if (announce) _notice('目录已刷新，共 ${entries.length} 项');
    } catch (error) {
      if (mounted && request == _fileRequest) {
        setState(() => _filesError = '$error');
        _notice('读取目录失败：$error');
      }
    } finally {
      if (mounted && request == _fileRequest) {
        setState(() => _filesLoading = false);
      }
    }
  }

  void _selectSection(_DeviceSection value) {
    setState(() => _section = value);
    if (value == _DeviceSection.files && !_filesLoaded) {
      unawaited(_loadFiles());
    }
  }

  Future<void> _openFolder(AndroidFileEntry entry) async {
    _fileSelectionMode = false;
    _selectedFilePaths.clear();
    _phonePath = entry.path;
    _filesLoaded = false;
    await _loadFiles();
  }

  Future<void> _goUp() async {
    if (_phonePath == AdbFileService.rootPath) return;
    _fileSelectionMode = false;
    _selectedFilePaths.clear();
    _phonePath = _fileService.parentOf(_phonePath);
    _filesLoaded = false;
    await _loadFiles();
  }

  Future<void> _goHome() async {
    if (_phonePath == AdbFileService.rootPath) return;
    _fileSelectionMode = false;
    _selectedFilePaths.clear();
    _phonePath = AdbFileService.rootPath;
    _filesLoaded = false;
    await _loadFiles();
  }

  void _toggleFileSelectionMode() {
    if (_fileOperation != null || _entries.isEmpty) return;
    setState(() {
      _fileSelectionMode = !_fileSelectionMode;
      if (!_fileSelectionMode) _selectedFilePaths.clear();
    });
  }

  void _toggleFileSelection(AndroidFileEntry entry) {
    if (_fileOperation != null || !_fileSelectionMode) return;
    setState(() {
      if (!_selectedFilePaths.add(entry.path)) {
        _selectedFilePaths.remove(entry.path);
      }
    });
  }

  void _selectAllFiles() {
    if (_fileOperation != null || !_fileSelectionMode) return;
    setState(() {
      _selectedFilePaths.addAll(_entries.map((entry) => entry.path));
    });
  }

  void _clearFileSelection() {
    if (_fileOperation != null || !_fileSelectionMode) return;
    setState(_selectedFilePaths.clear);
  }

  Future<void> _uploadFiles() async {
    if (_fileOperation != null) return;
    final selected = await FilePicker.pickFiles();
    if (selected.isEmpty || !mounted) return;
    await _uploadLocalPaths(
      selected
          .map((item) => item.path ?? '')
          .where((path) => path.isNotEmpty)
          .toList(),
    );
  }

  Future<void> _uploadLocalPaths(List<String> paths) async {
    if (_fileOperation != null || paths.isEmpty) return;
    final targetDirectory = _phonePath;
    _setFileOperation('正在上传 0/${paths.length}…', progress: 0);
    var uploaded = 0;
    var processed = 0;
    try {
      for (var index = 0; index < paths.length; index++) {
        final path = paths[index];
        try {
          final type = await FileSystemEntity.type(path, followLinks: true);
          if (type == FileSystemEntityType.file) {
            await _fileService.upload(File(path), targetDirectory);
          } else if (type == FileSystemEntityType.directory) {
            await _fileService.uploadDirectory(
              Directory(path),
              targetDirectory,
            );
          } else {
            continue;
          }
          uploaded++;
        } finally {
          processed++;
          _setFileOperation(
            '正在上传 $uploaded/${paths.length}…',
            progress: processed / paths.length,
          );
        }
      }
      _setFileOperation(
        '已上传 $uploaded 项到 ${_fileService.describePath(targetDirectory)}',
        progress: 1,
      );
      _directoryCache.clear();
      _notice(
        '已上传 $uploaded/${paths.length} 项到 ${_fileService.describePath(targetDirectory)}',
      );
      await _loadFiles();
    } catch (error) {
      if (mounted) {
        _directoryCache.clear();
        _setFileOperation('上传失败：$error');
        unawaited(_loadFiles());
        _notice('已上传 $uploaded/${paths.length} 项，上传失败：$error');
      }
    } finally {
      if (mounted) {
        await Future<void>.delayed(const Duration(seconds: 2));
        _setFileOperation(null);
      }
    }
  }

  Future<FileSystemEntity> _copyEntryToComputerInternal(
    AndroidFileEntry entry,
  ) async {
    if (entry.isDirectory) {
      return _fileService.copyDirectoryToComputer(
        entry.path,
        widget.workspace.fromAndroid,
      );
    }
    return _fileService.download(entry.path, widget.workspace.fromAndroid);
  }

  Future<void> _copyEntryToComputer(AndroidFileEntry entry) async {
    if (_fileOperation != null) return;
    _setFileOperation('正在复制 ${entry.name} 到本机…');
    FileSystemEntity? copied;
    try {
      copied = await _copyEntryToComputerInternal(entry);
    } catch (error) {
      if (mounted) {
        _setFileOperation('复制到本机失败：$error');
        _notice('复制到本机失败：$error');
      }
    } finally {
      _setFileOperation(null);
    }
    if (copied == null || !mounted) return;
    if (copied is Directory) {
      await _showSavedPath('文件夹已复制到本机', copied.path, isDirectory: true);
    } else {
      await _showSavedFile('文件已复制到本机', copied as File);
    }
  }

  Future<void> _copySelectedEntriesToComputer() async {
    if (_fileOperation != null || !_fileSelectionMode) return;
    final selected = _entries
        .where((entry) => _selectedFilePaths.contains(entry.path))
        .toList();
    if (selected.isEmpty) return;
    _setFileOperation('正在复制 0/${selected.length} 到本机…', progress: 0);
    final failures = <String>[];
    var copied = 0;
    var completed = 0;
    await runTransferBatch(selected, (entry) async {
      try {
        await _copyEntryToComputerInternal(entry);
        copied++;
      } catch (error) {
        failures.add('${entry.name}：$error');
      } finally {
        completed++;
        _setFileOperation(
          '正在复制 $completed/${selected.length} 到本机…',
          progress: completed / selected.length,
        );
      }
    });
    if (!mounted) return;
    setState(() {
      _fileOperation = null;
      _fileOperationProgress = null;
      _fileSelectionMode = false;
      _selectedFilePaths.clear();
    });
    if (failures.isEmpty) {
      await _showSavedPath(
        '已复制 $copied 项到本机',
        widget.workspace.fromAndroid.path,
        isDirectory: true,
      );
    } else {
      _notice(
        '已复制 $copied/${selected.length} 项，失败 ${failures.length} 项：${failures.first}',
        directory: copied > 0 ? widget.workspace.fromAndroid.path : null,
      );
    }
  }

  Future<void> _deleteSelectedEntries() async {
    if (_fileOperation != null || !_fileSelectionMode) return;
    final selected = _entries
        .where((entry) => _selectedFilePaths.contains(entry.path))
        .toList();
    if (selected.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除所选文件'),
        content: Text('确定删除选中的 ${selected.length} 项吗？此操作不可恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    _setFileOperation('正在删除 0/${selected.length}…', progress: 0);
    final failures = <String>[];
    var deleted = 0;
    var completed = 0;
    for (var index = 0; index < selected.length; index++) {
      final entry = selected[index];
      _setFileOperation(
        '正在删除 ${index + 1}/${selected.length}：${entry.name}',
        progress: completed / selected.length,
      );
      try {
        await _fileService.delete(entry.path);
        deleted++;
      } catch (error) {
        failures.add('${entry.name}：$error');
      } finally {
        completed++;
        _setFileOperation(
          '正在删除 $completed/${selected.length}…',
          progress: completed / selected.length,
        );
      }
    }
    if (!mounted) return;
    setState(() {
      _fileOperation = null;
      _fileOperationProgress = null;
      _fileSelectionMode = false;
      _selectedFilePaths.clear();
    });
    _directoryCache.clear();
    await _loadFiles();
    if (!mounted) return;
    if (failures.isNotEmpty) {
      await _showMessage(
        '部分文件删除失败',
        '已删除 $deleted/${selected.length} 项。\n\n'
            '失败 ${failures.length} 项：\n${failures.join('\n')}',
      );
    } else {
      _notice('已删除 $deleted 项');
    }
  }

  List<PopupMenuEntry<_FileEntryAction>> _fileEntryMenuItems() => const [
    PopupMenuItem(value: _FileEntryAction.copyToComputer, child: Text('复制到本机')),
    PopupMenuItem(value: _FileEntryAction.rename, child: Text('重命名')),
    PopupMenuItem(value: _FileEntryAction.delete, child: Text('删除')),
  ];

  Future<void> _handleFileEntryAction(
    AndroidFileEntry entry,
    _FileEntryAction action,
  ) async {
    switch (action) {
      case _FileEntryAction.copyToComputer:
        await _copyEntryToComputer(entry);
      case _FileEntryAction.rename:
        await _renameEntry(entry);
      case _FileEntryAction.delete:
        await _deleteEntry(entry);
    }
  }

  Future<void> _showEntryContextMenu(
    AndroidFileEntry entry,
    Offset globalPosition,
  ) async {
    final overlay =
        Overlay.of(context).context.findRenderObject() as RenderBox?;
    if (overlay == null) return;
    final selected = await showMenu<_FileEntryAction>(
      context: context,
      position: RelativeRect.fromLTRB(
        globalPosition.dx,
        globalPosition.dy,
        overlay.size.width - globalPosition.dx,
        overlay.size.height - globalPosition.dy,
      ),
      items: _fileEntryMenuItems(),
    );
    if (!mounted || selected == null) return;
    await _handleFileEntryAction(entry, selected);
  }

  Future<void> _createFolder() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('新建文件夹'),
        content: SizedBox(
          width: 360,
          child: TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(labelText: '文件夹名称'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty) return;
    try {
      await _fileService.createDirectory(_phonePath, name);
      _directoryCache.clear();
      _notice('已新建文件夹：$name');
      await _loadFiles();
    } catch (error) {
      if (mounted) {
        _notice('新建文件夹失败：$error');
      }
    }
  }

  Future<void> _renameEntry(AndroidFileEntry entry) async {
    final controller = TextEditingController(text: entry.name);
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('重命名'),
        content: SizedBox(
          width: 360,
          child: TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(labelText: '新名称'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty || name == entry.name) return;
    try {
      await _fileService.rename(entry.path, name);
      _directoryCache.clear();
      _notice('已重命名为：$name');
      await _loadFiles();
    } catch (error) {
      if (mounted) {
        _notice('重命名失败：$error');
      }
    }
  }

  Future<void> _deleteEntry(AndroidFileEntry entry) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除文件'),
        content: Text('确定删除 ${entry.name} 吗？此操作不可恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await _fileService.delete(entry.path);
      _directoryCache.clear();
      _notice('已删除 ${entry.name}');
      await _loadFiles();
    } catch (error) {
      if (mounted) {
        _notice('删除失败：$error');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Row(
        children: [
          _buildSidebar(context),
          const VerticalDivider(width: 1),
          Expanded(
            child: IndexedStack(
              index: _section.index,
              children: [
                _buildQuickActions(context),
                AppManagementView(
                  active: _section == _DeviceSection.apps,
                  actions: _actions,
                  packageRevision: _packageRevision,
                ),
                _buildFileManager(context),
                MediaGalleryView(
                  key: const ValueKey('media-gallery-view'),
                  active: _section == _DeviceSection.gallery,
                  service: _mediaService,
                  workspace: widget.workspace,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _editDeviceRemark() async {
    final save = widget.onSaveRemark;
    if (save == null) return;
    var value = widget.remark ?? '';
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('设置备注名'),
        content: SizedBox(
          width: 320,
          child: TextFormField(
            key: const Key('device-remark-input'),
            initialValue: value,
            autofocus: true,
            textInputAction: TextInputAction.done,
            decoration: const InputDecoration(
              labelText: '备注名',
              helperText: '留空可清除备注名',
            ),
            onChanged: (text) => value = text,
            onFieldSubmitted: (text) => Navigator.pop(dialogContext, text),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, value),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    if (!mounted || result == null) return;
    try {
      await save(result);
      _notice(result.trim().isEmpty ? '已清除备注名' : '备注名已保存');
    } catch (error) {
      if (mounted) {
        _notice('保存备注名失败：$error');
      }
    }
  }

  Future<void> _showDeviceAvatarMenu(TapUpDetails tap) async {
    final overlay =
        Navigator.of(context).overlay!.context.findRenderObject()! as RenderBox;
    final anchor = overlay.globalToLocal(tap.globalPosition);
    final selected = await showMenu<_DeviceAvatarAction>(
      context: context,
      position: RelativeRect.fromSize(anchor & Size.zero, overlay.size),
      items: [
        PopupMenuItem(
          value: _DeviceAvatarAction.setRemark,
          enabled: widget.onSaveRemark != null,
          child: const ListTile(
            leading: Icon(Icons.edit_outlined),
            title: Text('设置备注名'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            minVerticalPadding: 0,
          ),
        ),
        PopupMenuItem(
          value: _DeviceAvatarAction.changeIcon,
          enabled: widget.onSaveIcon != null,
          child: const ListTile(
            leading: Icon(Icons.image_outlined),
            title: Text('修改图标'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            minVerticalPadding: 0,
          ),
        ),
      ],
    );
    if (!mounted) return;
    switch (selected) {
      case _DeviceAvatarAction.setRemark:
        await _editDeviceRemark();
      case _DeviceAvatarAction.changeIcon:
        await _editDeviceIcon();
      case null:
        break;
    }
  }

  Future<void> _editDeviceIcon({String? droppedPath}) async {
    final save = widget.onSaveIcon;
    if (save == null || _editingIcon) return;
    setState(() {
      _editingIcon = true;
      _draggingIcon = false;
    });
    try {
      var path = droppedPath;
      if (path == null) {
        final file = await FilePicker.pickFile(
          dialogTitle: '选择手机图标',
          type: FileType.custom,
          allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp'],
        );
        path = file?.path;
      }
      if (path == null || !mounted) return;
      final image = await loadDeviceIconSource(path);
      if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
      final icon = await showDeviceIconCropDialog(context, image);
      if (!mounted || icon == null) return;
      await save(icon);
      _notice('手机图标已更新');
    } catch (error) {
      final message = error is FormatException ? error.message : error;
      _notice('修改图标失败：$message');
    } finally {
      if (mounted) setState(() => _editingIcon = false);
    }
  }

  Widget _buildDeviceAvatar(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final canCustomize =
        widget.onSaveRemark != null || widget.onSaveIcon != null;
    return ValueListenableBuilder<int>(
      valueListenable: appRouteTracker.revision,
      builder: (builderContext, _, _) {
        final routeCurrent = ModalRoute.isCurrentOf(builderContext) ?? true;
        final canDrop =
            widget.onSaveIcon != null && !_editingIcon && routeCurrent;
        return DropTarget(
          key: const Key('device-icon-drop-target'),
          enable: canDrop,
          onDragEntered: (_) {
            if (canDrop) setState(() => _draggingIcon = true);
          },
          onDragExited: (_) {
            if (!_draggingIcon) return;
            // The plugin also sends exit synchronously when disabled by a rebuild.
            if (!canDrop) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _draggingIcon) {
                  setState(() => _draggingIcon = false);
                }
              });
            } else {
              setState(() => _draggingIcon = false);
            }
          },
          onDragDone: (details) {
            setState(() => _draggingIcon = false);
            if (!canDrop) return;
            final files = details.files;
            if (files.length != 1 ||
                files.single is! DropItemFile ||
                files.single.path.isEmpty) {
              _notice('请拖入一张图片作为手机图标');
              return;
            }
            unawaited(_editDeviceIcon(droppedPath: files.single.path));
          },
          child: Tooltip(
            key: const Key('device-avatar'),
            message: canCustomize ? '点击查看系统信息，右击或拖入图片可自定义' : '查看系统信息',
            child: Material(
              color: colors.surfaceContainerHighest,
              shape: CircleBorder(
                side: BorderSide(color: colors.outlineVariant),
              ),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: _actionBusy || _editingIcon ? null : _showSystemInfo,
                onSecondaryTapUp: canCustomize && !_editingIcon
                    ? _showDeviceAvatarMenu
                    : null,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    SizedBox.square(
                      dimension: 72,
                      child: Center(
                        child: AndroidVersionAvatar(
                          version: widget.device.androidVersion,
                          radius: 36,
                          customIcon: widget.customIcon,
                        ),
                      ),
                    ),
                    if (_draggingIcon && canDrop)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: ShapeDecoration(
                              color: colors.primaryContainer.withValues(
                                alpha: .9,
                              ),
                              shape: CircleBorder(
                                side: BorderSide(
                                  color: colors.primary,
                                  width: 2,
                                ),
                              ),
                            ),
                            child: Icon(
                              Icons.add_photo_alternate_outlined,
                              color: colors.onPrimaryContainer,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildSidebar(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final battery = widget.device.battery;
    final systemLine = widget.device.androidVersion?.isNotEmpty == true
        ? 'Android ${widget.device.androidVersion}'
        : 'Android 版本未知';
    final storageLine = widget.device.storageText?.isNotEmpty == true
        ? widget.device.storageText!
        : '存储信息未知';
    return Container(
      width: 270,
      color: colors.surfaceContainerLow,
      child: ListView(
        key: const Key('device-detail-sidebar'),
        primary: false,
        padding: EdgeInsets.zero,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 2),
            child: Row(
              children: [
                IconButton(
                  tooltip: '返回设备列表',
                  onPressed: () => Navigator.maybePop(context),
                  style: IconButton.styleFrom(
                    backgroundColor: colors.surface,
                    side: BorderSide(color: colors.outlineVariant),
                  ),
                  icon: const Icon(Icons.arrow_back, size: 19),
                ),
                const Spacer(),
                if (_recordingSession != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: colors.errorContainer,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.fiber_manual_record,
                            color: colors.error,
                            size: 12,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            '录屏中',
                            style: TextStyle(
                              color: colors.onErrorContainer,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Center(child: _buildDeviceAvatar(context)),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 184),
                child: Text(
                  widget.device.displayTitle,
                  key: const Key('device-original-name'),
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Column(
              children: [
                if (widget.remark case final String remark) ...[
                  const SizedBox(height: 3),
                  Tooltip(
                    message: remark,
                    child: Text(
                      remark,
                      key: const Key('device-remark-name'),
                      textAlign: TextAlign.center,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
                if (widget.device.state == 'device') ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: colors.primaryContainer,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      widget.device.transportLabel,
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onPrimaryContainer,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                _SidebarInfoLine(
                  key: const Key('device-system-line'),
                  text: systemLine,
                ),
                const SizedBox(height: 6),
                _SidebarInfoLine(
                  key: const Key('device-battery-line'),
                  text: '电量 ${battery == null ? '--' : '$battery%'}',
                  color: battery != null && battery < 20 ? colors.error : null,
                ),
                const SizedBox(height: 6),
                _SidebarInfoLine(
                  key: const Key('device-storage-line'),
                  text: storageLine,
                ),
              ],
            ),
          ),
          const SizedBox(height: 22),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Column(
              children: [
                _SidebarItem(
                  icon: Icons.grid_view_rounded,
                  label: '快捷功能',
                  selected: _section == _DeviceSection.quickActions,
                  onTap: () => _selectSection(_DeviceSection.quickActions),
                ),
                const SizedBox(height: 6),
                _SidebarItem(
                  icon: Icons.apps_rounded,
                  label: '应用管理',
                  selected: _section == _DeviceSection.apps,
                  onTap: () => _selectSection(_DeviceSection.apps),
                ),
                const SizedBox(height: 6),
                _SidebarItem(
                  icon: Icons.folder_outlined,
                  label: '文件管理',
                  selected: _section == _DeviceSection.files,
                  onTap: () => _selectSection(_DeviceSection.files),
                ),
                const SizedBox(height: 6),
                _SidebarItem(
                  icon: Icons.photo_library_outlined,
                  label: '相册',
                  selected: _section == _DeviceSection.gallery,
                  onTap: () => _selectSection(_DeviceSection.gallery),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }

  Widget _buildQuickActions(BuildContext context) {
    final recording = _recordingSession != null;
    final colors = Theme.of(context).colorScheme;
    final content = Padding(
      padding: const EdgeInsets.fromLTRB(28, 24, 28, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '快捷功能',
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 5),
                    Text(
                      '将 APK 拖到此页面安装到手机',
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              if (widget.quickActionButtons case final Widget buttons) ...[
                const SizedBox(width: 12),
                buttons,
              ],
            ],
          ),
          const SizedBox(height: 14),
          ?widget.quickActionStatus,
          if (_actionBusy)
            const Padding(
              padding: EdgeInsets.only(bottom: 10),
              child: LinearProgressIndicator(),
            ),
          const SizedBox(height: 8),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth >= 960
                    ? 3
                    : constraints.maxWidth >= 440
                    ? 2
                    : 1;
                const spacing = 14.0;
                const bottomPadding = 8.0;
                final rows = (6 / columns).ceil();
                final availableHeight =
                    constraints.maxHeight -
                    bottomPadding -
                    spacing * (rows - 1);
                final cardHeight = (availableHeight / rows)
                    .clamp(116.0, 156.0)
                    .toDouble();
                final cardWidth =
                    (constraints.maxWidth - spacing * (columns - 1)) / columns;
                final actions = [
                  _QuickActionCard(
                    icon: Icons.photo_camera_outlined,
                    color: colors.primary,
                    title: '保存截图',
                    subtitle: '保存当前屏幕到缓存目录',
                    onTap: _actionBusy ? null : _saveScreenshot,
                  ),
                  _QuickActionCard(
                    icon: recording
                        ? Icons.stop_circle_outlined
                        : Icons.videocam_outlined,
                    color: recording ? colors.error : const Color(0xffe4a43b),
                    title: recording ? '结束录屏' : '开始录屏',
                    subtitle: recording ? '结束并保存到缓存目录' : '最长 3 分钟',
                    onTap: _actionBusy ? null : _toggleRecording,
                  ),
                  _QuickActionCard(
                    icon: Icons.restart_alt,
                    color: const Color(0xffd99a36),
                    title: '清除数据并重启',
                    subtitle: '清除当前前台应用数据并重新打开',
                    onTap: _actionBusy ? null : _clearCurrentAppAndRestart,
                  ),
                  _QuickActionCard(
                    icon: Icons.layers_outlined,
                    color: colors.secondary,
                    title: '当前 Activity',
                    subtitle: '查看当前前台应用和页面',
                    onTap: _actionBusy ? null : _showCurrentActivity,
                  ),
                  _QuickActionCard(
                    icon: Icons.delete_forever_outlined,
                    color: colors.error,
                    title: '卸载应用',
                    subtitle: '卸载当前前台应用及其数据',
                    onTap: _actionBusy ? null : _uninstallCurrentApp,
                  ),
                  _QuickActionCard(
                    icon: Icons.file_download_outlined,
                    color: colors.secondary,
                    title: '导出 APK',
                    subtitle: '导出当前应用，支持分包 APK\nPlay 应用需目标设备登录同一 Google 账号',
                    onTap: _actionBusy ? null : _exportCurrentApk,
                  ),
                ];
                final grid = Wrap(
                  spacing: spacing,
                  runSpacing: spacing,
                  children: [
                    for (final action in actions)
                      SizedBox(
                        width: cardWidth,
                        height: cardHeight,
                        child: action,
                      ),
                  ],
                );
                final gridHeight = rows * cardHeight + spacing * (rows - 1);
                if (gridHeight <= constraints.maxHeight - bottomPadding) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: bottomPadding),
                    child: Center(child: grid),
                  );
                }
                return SingleChildScrollView(
                  padding: const EdgeInsets.only(bottom: bottomPadding),
                  child: grid,
                );
              },
            ),
          ),
        ],
      ),
    );
    return ValueListenableBuilder<int>(
      valueListenable: appRouteTracker.revision,
      builder: (builderContext, _, _) {
        final canDrop =
            _section == _DeviceSection.quickActions &&
            !_actionBusy &&
            (ModalRoute.isCurrentOf(builderContext) ?? true);
        return DropTarget(
          key: const Key('quick-actions-drop-target'),
          enable: canDrop,
          onDragEntered: (_) {
            if (canDrop && mounted) setState(() => _isDraggingApk = true);
          },
          onDragExited: (_) {
            if (mounted) setState(() => _isDraggingApk = false);
          },
          onDragDone: (details) {
            if (mounted) setState(() => _isDraggingApk = false);
            if (!canDrop) return;
            final paths = details.files
                .map((item) => item.path)
                .where((path) => path.isNotEmpty)
                .toList();
            unawaited(_installDroppedApks(paths));
          },
          child: Stack(
            children: [
              content,
              if (_isDraggingApk)
                Positioned.fill(
                  child: IgnorePointer(
                    child: Container(
                      margin: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: colors.primaryContainer.withValues(alpha: 0.94),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: colors.primary, width: 2),
                      ),
                      alignment: Alignment.center,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.android,
                            size: 44,
                            color: colors.onPrimaryContainer,
                          ),
                          const SizedBox(height: 10),
                          Text(
                            '释放鼠标安装 APK 到手机',
                            style: Theme.of(context).textTheme.titleMedium
                                ?.copyWith(color: colors.onPrimaryContainer),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildFileManager(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final displayPath = _fileService.describePath(_phonePath);
    final content = Padding(
      padding: const EdgeInsets.fromLTRB(28, 24, 28, 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '文件管理',
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 5),
                    Text(
                      '浏览手机共享存储，上传、下载和多选操作。',
                      style: Theme.of(context).textTheme.bodyMedium
                          ?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  OutlinedButton.icon(
                    onPressed:
                        _fileOperation != null ||
                            _filesLoading ||
                            _fileSelectionMode
                        ? null
                        : _uploadFiles,
                    icon: const Icon(Icons.upload_file, size: 18),
                    label: const Text('上传'),
                  ),
                  OutlinedButton.icon(
                    key: const Key('file-select-mode'),
                    onPressed:
                        _fileOperation != null ||
                            _filesLoading ||
                            _entries.isEmpty
                        ? null
                        : _toggleFileSelectionMode,
                    icon: Icon(
                      _fileSelectionMode ? Icons.close : Icons.checklist,
                      size: 18,
                    ),
                    label: Text(_fileSelectionMode ? '退出多选' : '多选'),
                  ),
                  FilledButton.tonalIcon(
                    onPressed:
                        _fileOperation != null ||
                            _filesLoading ||
                            _fileSelectionMode
                        ? null
                        : _createFolder,
                    icon: const Icon(
                      Icons.create_new_folder_outlined,
                      size: 18,
                    ),
                    label: const Text('新建文件夹'),
                  ),
                ],
              ),
            ],
          ),
          if (_fileOperation case final operation?) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(
              key: const Key('file-operation-progress'),
              value: _fileOperationProgress,
            ),
            const SizedBox(height: 7),
            Text(
              operation,
              key: const Key('file-operation-label'),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              IconButton(
                tooltip: '上级目录',
                onPressed:
                    _phonePath == AdbFileService.rootPath ||
                        _fileOperation != null
                    ? null
                    : _goUp,
                style: IconButton.styleFrom(
                  backgroundColor: colors.surfaceContainerLow,
                  side: BorderSide(color: colors.outlineVariant),
                ),
                icon: const Icon(Icons.arrow_back, size: 19),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: colors.outlineVariant),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.folder_outlined,
                        size: 18,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              displayPath,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            const SizedBox(height: 1),
                            Text(
                              _phonePath,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(fontSize: 11),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                tooltip: '主页',
                onPressed:
                    _phonePath == AdbFileService.rootPath ||
                        _fileOperation != null
                    ? null
                    : _goHome,
                style: IconButton.styleFrom(
                  backgroundColor: colors.surfaceContainerLow,
                  side: BorderSide(color: colors.outlineVariant),
                ),
                icon: const Icon(Icons.home_outlined, size: 19),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: '刷新',
                onPressed: _filesLoading || _fileOperation != null
                    ? null
                    : () => _loadFiles(announce: true),
                style: IconButton.styleFrom(
                  backgroundColor: colors.surfaceContainerLow,
                  side: BorderSide(color: colors.outlineVariant),
                ),
                icon: _filesLoading
                    ? const SizedBox.square(
                        dimension: 17,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh, size: 19),
              ),
            ],
          ),
          if (_fileSelectionMode) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: colors.primaryContainer.withValues(alpha: .55),
                borderRadius: BorderRadius.circular(11),
                border: Border.all(
                  color: colors.primary.withValues(alpha: .28),
                ),
              ),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '已选择 ${_selectedFilePaths.length} 项',
                    key: const Key('file-selected-count'),
                    style: Theme.of(context).textTheme.labelLarge
                        ?.copyWith(color: colors.onPrimaryContainer),
                  ),
                  TextButton(
                    key: const Key('file-select-all'),
                    onPressed: _fileOperation == null ? _selectAllFiles : null,
                    child: const Text('全选当前'),
                  ),
                  TextButton(
                    key: const Key('file-clear-selection'),
                    onPressed:
                        _fileOperation == null && _selectedFilePaths.isNotEmpty
                        ? _clearFileSelection
                        : null,
                    child: const Text('清空'),
                  ),
                  FilledButton.icon(
                    key: const Key('file-copy-selected'),
                    onPressed:
                        _fileOperation == null && _selectedFilePaths.isNotEmpty
                        ? _copySelectedEntriesToComputer
                        : null,
                    icon: const Icon(Icons.download_outlined, size: 17),
                    label: const Text('复制到本机'),
                  ),
                  OutlinedButton.icon(
                    key: const Key('file-delete-selected'),
                    onPressed:
                        _fileOperation == null && _selectedFilePaths.isNotEmpty
                        ? _deleteSelectedEntries
                        : null,
                    icon: const Icon(Icons.delete_outline, size: 17),
                    label: const Text('删除'),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          if (_filesLoading)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: LinearProgressIndicator(),
            ),
          if (_filesError != null)
            Container(
              margin: const EdgeInsets.only(bottom: 9),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: colors.errorContainer,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                _filesError!,
                style: TextStyle(color: colors.onErrorContainer),
              ),
            ),
          Expanded(
            child: Card(
              margin: EdgeInsets.zero,
              child: _entries.isEmpty && !_filesLoading && _filesError == null
                  ? const Center(child: Text('此目录为空'))
                  : ListView.separated(
                      itemCount: _entries.length,
                      separatorBuilder: (_, _) => const Divider(height: 1),
                      itemBuilder: (context, index) {
                        final entry = _entries[index];
                        final selected = _selectedFilePaths.contains(
                          entry.path,
                        );
                        return GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onSecondaryTapDown:
                              _fileOperation == null &&
                                  !_fileSelectionMode &&
                                  !_filesLoading
                              ? (details) => _showEntryContextMenu(
                                  entry,
                                  details.globalPosition,
                                )
                              : null,
                          child: InkWell(
                            onTap:
                                _fileOperation != null ||
                                    (_filesLoading && !entry.isDirectory)
                                ? null
                                : () {
                                    if (_fileSelectionMode) {
                                      _toggleFileSelection(entry);
                                    } else if (entry.isDirectory) {
                                      _openFolder(entry);
                                    } else {
                                      _copyEntryToComputer(entry);
                                    }
                                  },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 9,
                              ),
                              child: Row(
                                children: [
                                  if (_fileSelectionMode)
                                    Checkbox(
                                      key: ValueKey(
                                        'file-select-${entry.name}',
                                      ),
                                      value: selected,
                                      onChanged: _fileOperation == null
                                          ? (_) => _toggleFileSelection(entry)
                                          : null,
                                    ),
                                  Container(
                                    width: 34,
                                    height: 34,
                                    decoration: BoxDecoration(
                                      color: entry.isDirectory
                                          ? colors.primaryContainer
                                          : colors.secondaryContainer,
                                      borderRadius: BorderRadius.circular(9),
                                    ),
                                    child: Icon(
                                      entry.isDirectory
                                          ? Icons.folder_outlined
                                          : Icons.insert_drive_file_outlined,
                                      size: 18,
                                      color: entry.isDirectory
                                          ? colors.onPrimaryContainer
                                          : colors.onSecondaryContainer,
                                    ),
                                  ),
                                  const SizedBox(width: 11),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          entry.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleSmall,
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          '${entry.isDirectory ? '文件夹' : formatFileSize(entry.size)} · ${formatFileTime(entry.modified)}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: Theme.of(context)
                                              .textTheme
                                              .bodySmall,
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (!_fileSelectionMode)
                                    if (entry.isDirectory)
                                      Icon(
                                        Icons.chevron_right,
                                        size: 18,
                                        color: colors.onSurfaceVariant
                                            .withValues(alpha: .72),
                                      )
                                    else
                                      PopupMenuButton<_FileEntryAction>(
                                        key: ValueKey(
                                          'file-more-${entry.name}',
                                        ),
                                        tooltip: '更多操作',
                                        enabled:
                                            _fileOperation == null &&
                                            !_filesLoading,
                                        itemBuilder: (_) =>
                                            _fileEntryMenuItems(),
                                        onSelected: (action) {
                                          unawaited(
                                            _handleFileEntryAction(
                                              entry,
                                              action,
                                            ),
                                          );
                                        },
                                        child: SizedBox(
                                          width: 34,
                                          height: 34,
                                          child: Center(
                                            child: Icon(
                                              Icons.more_horiz,
                                              size: 18,
                                              color: colors.onSurfaceVariant
                                                  .withValues(alpha: .72),
                                            ),
                                          ),
                                        ),
                                      ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
            decoration: BoxDecoration(
              color: colors.primaryContainer.withValues(alpha: .34),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colors.primary.withValues(alpha: .34)),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.upload_file_outlined,
                  size: 18,
                  color: colors.onPrimaryContainer,
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    '拖入文件上传到当前目录',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colors.onPrimaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return ValueListenableBuilder<int>(
      valueListenable: appRouteTracker.revision,
      builder: (builderContext, _, _) {
        final canDrop =
            _section == _DeviceSection.files &&
            _fileOperation == null &&
            (ModalRoute.isCurrentOf(builderContext) ?? true);
        return DropTarget(
          enable: canDrop,
          onDragEntered: (_) {
            if (canDrop && mounted) setState(() => _isDragging = true);
          },
          onDragExited: (_) {
            if (mounted) setState(() => _isDragging = false);
          },
          onDragDone: (details) {
            if (mounted) setState(() => _isDragging = false);
            if (!canDrop) return;
            final paths = details.files
                .map((item) => item.path)
                .where((path) => path.isNotEmpty)
                .toList();
            unawaited(_uploadLocalPaths(paths));
          },
          child: Stack(
            children: [
              content,
              if (_isDragging)
                Positioned.fill(
                  child: IgnorePointer(
                    child: Container(
                      margin: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: colors.primaryContainer.withValues(alpha: 0.88),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: colors.primary, width: 2),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        '释放鼠标上传到当前目录',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(color: colors.onPrimaryContainer),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _SidebarInfoLine extends StatelessWidget {
  const _SidebarInfoLine({super.key, required this.text, this.color});

  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Center(
        child: Text(
          text,
          textAlign: TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: color ?? colors.onSurfaceVariant,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  const _SidebarItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: selected ? colors.primaryContainer : Colors.transparent,
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Icon(
                icon,
                size: 19,
                color: selected
                    ? colors.onPrimaryContainer
                    : colors.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Text(
                label,
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: selected
                      ? colors.onPrimaryContainer
                      : colors.onSurfaceVariant,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickActionCard extends StatelessWidget {
  const _QuickActionCard({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final enabled = onTap != null;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(15, 12, 12, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: enabled ? .14 : .07),
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(
                        color: color.withValues(alpha: enabled ? .18 : .08),
                      ),
                    ),
                    child: Icon(
                      icon,
                      color: enabled ? color : colors.onSurfaceVariant,
                      size: 19,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    width: 24,
                    height: 24,
                    decoration: BoxDecoration(
                      color: colors.surfaceContainerHighest.withValues(
                        alpha: enabled ? .56 : .25,
                      ),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      Icons.arrow_forward_rounded,
                      size: 14,
                      color: colors.onSurfaceVariant.withValues(
                        alpha: enabled ? .78 : .35,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: colors.onSurfaceVariant, height: 1.4),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
