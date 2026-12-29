import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../services/adb_quick_actions.dart';
import '../widgets/operation_notice.dart';

enum _AppOperation {
  clearCache('清除缓存', '正在清除缓存', Icons.cleaning_services_outlined),
  uninstall('卸载', '正在卸载', Icons.delete_outline_rounded),
  export('导出 APK', '正在导出 APK', Icons.download_outlined);

  const _AppOperation(this.label, this.progress, this.icon);
  final String label;
  final String progress;
  final IconData icon;
}

class AppManagementView extends StatefulWidget {
  const AppManagementView({
    super.key,
    required this.active,
    required this.actions,
    this.packageRevision = 0,
  });

  final bool active;
  final AdbQuickActions actions;
  final int packageRevision;

  @override
  State<AppManagementView> createState() => _AppManagementViewState();
}

class _AppManagementViewState extends State<AppManagementView> {
  var _kind = InstalledAppKind.nonSystem;
  final _lists = <InstalledAppKind, InstalledAppListing>{};
  final _requests = <InstalledAppKind, Object>{};
  final _errors = <InstalledAppKind, Object>{};
  final _scroll = ScrollController();
  String? _operation;
  bool _confirming = false;

  @override
  void initState() {
    super.initState();
    if (widget.active) unawaited(_load(_kind));
  }

  @override
  void didUpdateWidget(AppManagementView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final invalidated =
        widget.packageRevision != oldWidget.packageRevision ||
        widget.actions != oldWidget.actions;
    if (invalidated) {
      _requests.clear();
      _lists.clear();
      _errors.clear();
    }
    if (widget.active &&
        (invalidated || !oldWidget.active) &&
        !_lists.containsKey(_kind)) {
      unawaited(_load(_kind));
    }
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load(InstalledAppKind kind) async {
    if (_requests.containsKey(kind)) return;
    final request = Object();
    setState(() {
      _requests[kind] = request;
      _errors.remove(kind);
    });
    try {
      final result = await widget.actions.listInstalledApps(kind);
      if (!mounted || _requests[kind] != request) return;
      setState(() => _lists[kind] = result);
    } catch (error) {
      if (!mounted || _requests[kind] != request) return;
      setState(() => _errors[kind] = error);
    } finally {
      if (mounted && _requests[kind] == request) {
        setState(() => _requests.remove(kind));
      }
    }
  }

  void _select(InstalledAppKind kind) {
    if (_kind == kind) return;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    setState(() => _kind = kind);
    if (!_lists.containsKey(kind)) unawaited(_load(kind));
  }

  Future<void> _perform(InstalledApp app, _AppOperation operation) async {
    if (_operation != null || _confirming || _requests.containsKey(app.kind)) {
      return;
    }
    if (operation != _AppOperation.export) {
      setState(() => _confirming = true);
      final confirmed = await _confirm(app, operation);
      if (!mounted) return;
      setState(() => _confirming = false);
      if (confirmed != true) return;
    }
    setState(() => _operation = '${operation.progress}：${app.displayName}');
    try {
      switch (operation) {
        case _AppOperation.clearCache:
          await widget.actions.clearInstalledAppCache(app);
          if (mounted) {
            showOperationNotice(context, '已清除 ${app.displayName} 的缓存');
          }
        case _AppOperation.uninstall:
          await widget.actions.uninstallInstalledApp(app);
          if (!mounted) return;
          final listing = _lists[app.kind];
          if (listing != null) {
            setState(
              () => _lists[app.kind] = InstalledAppListing(
                listing.apps
                    .where(
                      (other) =>
                          other.packageName != app.packageName ||
                          other.userId != app.userId,
                    )
                    .toList(),
                packageNamesOnly: listing.packageNamesOnly,
              ),
            );
          }
          showOperationNotice(context, '已为所选 Android 用户卸载 ${app.displayName}');
        case _AppOperation.export:
          final result = await widget.actions.exportPackageApk(
            app.packageName,
            userId: app.userId,
          );
          if (mounted) showApkExportNotice(context, result);
      }
    } catch (error) {
      if (mounted) {
        showOperationNotice(
          context,
          '${app.displayName} · ${operation.label}失败：$error',
        );
      }
    } finally {
      if (mounted) setState(() => _operation = null);
    }
  }

  Future<bool?> _confirm(InstalledApp app, _AppOperation operation) {
    final uninstall = operation == _AppOperation.uninstall;
    final explanation = !uninstall
        ? '只清除缓存，不删除登录信息、设置或其他应用数据。'
        : '将为所选 Android 用户卸载此应用并删除其应用数据，该操作不可撤销。';
    return showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final colors = Theme.of(dialogContext).colorScheme;
        return AlertDialog(
          title: Text('确认${operation.label}？'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  app.displayName,
                  style: Theme.of(dialogContext).textTheme.titleMedium,
                ),
                if (app.name != null) SelectableText(app.packageName),
                const SizedBox(height: 12),
                Text(explanation),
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
              style: uninstall
                  ? FilledButton.styleFrom(
                      backgroundColor: colors.error,
                      foregroundColor: colors.onError,
                    )
                  : null,
              child: Text(operation.label),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final listing = _lists[_kind];
    final apps = listing?.apps ?? const <InstalledApp>[];
    final loading = _requests.containsKey(_kind);
    final error = _errors[_kind];
    final busy = _operation != null || _confirming;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(28, 24, 24, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text('应用管理', style: theme.textTheme.headlineMedium),
                  ),
                  IconButton(
                    tooltip: '刷新应用列表',
                    onPressed: busy || loading ? null : () => _load(_kind),
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  SegmentedButton<InstalledAppKind>(
                    segments: const [
                      ButtonSegment(
                        value: InstalledAppKind.nonSystem,
                        label: Text('非系统应用'),
                      ),
                      ButtonSegment(
                        value: InstalledAppKind.system,
                        label: Text('系统应用'),
                      ),
                    ],
                    selected: {_kind},
                    onSelectionChanged: (selection) =>
                        _select(selection.single),
                  ),
                  if (listing != null) ...[
                    const SizedBox(width: 12),
                    Text(
                      '${apps.length} 个应用',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
              if (listing?.packageNamesOnly == true) ...[
                const SizedBox(height: 8),
                Text(
                  '此设备暂时无法读取应用名称和图标，已显示包名。',
                  style: theme.textTheme.bodySmall,
                ),
              ],
              if (error != null && listing != null) ...[
                const SizedBox(height: 8),
                Text(
                  '刷新失败，保留上次结果：$error',
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ],
              if (_operation case final operation?) ...[
                const SizedBox(height: 12),
                Text(operation, maxLines: 1, overflow: TextOverflow.ellipsis),
              ],
            ],
          ),
        ),
        if (loading || _operation != null)
          const LinearProgressIndicator(minHeight: 2),
        if (listing == null || apps.isEmpty)
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      loading
                          ? '正在读取应用列表…'
                          : error != null
                          ? '读取应用列表失败：$error'
                          : '没有找到${_kind == InstalledAppKind.system ? '系统' : '非系统'}应用',
                      textAlign: TextAlign.center,
                    ),
                    if (error != null && !loading)
                      TextButton(
                        onPressed: () => _load(_kind),
                        child: const Text('重试'),
                      ),
                  ],
                ),
              ),
            ),
          )
        else
          Expanded(
            child: Scrollbar(
              controller: _scroll,
              child: ListView.separated(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(28, 0, 26, 20),
                itemCount: apps.length,
                separatorBuilder: (context, index) => const Divider(height: 1),
                itemBuilder: (context, index) =>
                    _buildAppRow(apps[index], busy || loading),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildAppRow(InstalledApp app, bool disabled) {
    final colors = Theme.of(context).colorScheme;
    final bytes = app.iconBytes;
    const fallback = Icon(Icons.android_rounded, size: 24);
    final canUninstall =
        app.kind == InstalledAppKind.nonSystem &&
        !widget.actions.isProtectedApp(app.packageName);
    return ListTile(
      key: ValueKey(app.packageName),
      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      leading: Container(
        width: 42,
        height: 42,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: colors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(10),
        ),
        child: bytes == null
            ? fallback
            : Image.memory(
                bytes,
                fit: BoxFit.contain,
                width: 38,
                height: 38,
                errorBuilder: (context, error, stack) => fallback,
              ),
      ),
      title: Text(
        app.displayName,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: app.name == null
          ? null
          : Text(app.packageName, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final operation in _AppOperation.values)
            if (operation != _AppOperation.uninstall || canUninstall)
              IconButton(
                tooltip: operation.label,
                onPressed: disabled ? null : () => _perform(app, operation),
                icon: Icon(operation.icon, size: 19),
              ),
        ],
      ),
    );
  }
}
