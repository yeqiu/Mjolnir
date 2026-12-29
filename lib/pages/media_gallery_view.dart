import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../widgets/operation_notice.dart';
import '../services/adb_media_service.dart';
import '../services/mjolnir_workspace.dart';
import '../services/macos_bridge.dart';
import '../services/transfer_batch.dart';

enum _MediaFilter { all, image, video }

enum _MediaAction { copy, clipboard, delete }

class MediaGalleryView extends StatefulWidget {
  const MediaGalleryView({
    super.key,
    required this.active,
    required this.service,
    required this.workspace,
    this.copyImageToClipboard,
    this.copyFileToClipboard,
    this.previewFile,
  });

  final bool active;
  final AdbMediaService service;
  final MjolnirWorkspace workspace;
  final Future<bool> Function(Uint8List bytes)? copyImageToClipboard;
  final Future<bool> Function(String path)? copyFileToClipboard;
  final Future<bool> Function(String path)? previewFile;

  @override
  State<MediaGalleryView> createState() => _MediaGalleryViewState();
}

class _MediaGalleryViewState extends State<MediaGalleryView> {
  List<AdbMediaItem> _items = const [];
  bool _loaded = false;
  bool _loading = false;
  String? _error;
  _MediaFilter _filter = _MediaFilter.all;
  bool _selectionMode = false;
  bool _copying = false;
  bool _deleting = false;
  bool _openingMedia = false;
  bool get _operating => _copying || _deleting || _openingMedia;
  String? _operationStatus;
  double? _operationProgress;
  final Set<String> _selectedMediaKeys = {};

  @override
  void initState() {
    super.initState();
    if (widget.active) unawaited(_loadMedia());
  }

  @override
  void didUpdateWidget(covariant MediaGalleryView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !oldWidget.active && !_loaded && !_loading) {
      unawaited(_loadMedia());
    }
  }

  @override
  void dispose() {
    super.dispose();
  }

  Future<void> _loadMedia({bool force = false}) async {
    if (_loading || _operating || (_loaded && !force)) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final items = await widget.service.loadLibrary();
      if (!mounted) return;
      setState(() {
        _items = items;
        _loaded = true;
        _loading = false;
        final validKeys = items.map((item) => item.cacheIdentity).toSet();
        _selectedMediaKeys.removeWhere((key) => !validKeys.contains(key));
      });
      if (force) _showNotice('相册已刷新，共 ${items.length} 项');
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (!_loaded) _error = '$error';
      });
      if (_loaded) _showNotice('刷新相册失败：$error');
    }
  }

  void _showNotice(String message) {
    if (mounted) showOperationNotice(context, message);
  }

  void _toggleSelectionMode() {
    if (_operating) return;
    setState(() {
      _selectionMode = !_selectionMode;
      if (!_selectionMode) _selectedMediaKeys.clear();
    });
  }

  void _toggleMediaSelection(AdbMediaItem item) {
    if (_operating) return;
    setState(() {
      final key = item.cacheIdentity;
      if (!_selectedMediaKeys.add(key)) {
        _selectedMediaKeys.remove(key);
      }
    });
  }

  Future<void> _copySelectedToComputer() async {
    if (_operating || _loading || _selectedMediaKeys.isEmpty) return;
    final selected = _items
        .where((item) => _selectedMediaKeys.contains(item.cacheIdentity))
        .toList();
    await _copyToComputer(selected, batch: true);
  }

  Future<void> _copyToComputer(
    List<AdbMediaItem> selected, {
    bool batch = false,
  }) async {
    if (_operating || _loading || selected.isEmpty) return;
    setState(() {
      _copying = true;
      _operationStatus = '正在复制 0/${selected.length}…';
      _operationProgress = 0;
    });
    final failures = <String>[];
    final itemProgress = <String, double>{};
    final itemWeights = {
      for (final item in selected)
        item.cacheIdentity: item.sizeBytes > 0 ? item.sizeBytes : 1,
    };
    final totalWeight = itemWeights.values.fold<int>(
      0,
      (total, weight) => total + weight,
    );
    var lastReportedProgress = 0.0;
    var copied = 0;
    var completed = 0;

    double aggregateProgress() {
      var completedWeight = 0.0;
      for (final item in selected) {
        final key = item.cacheIdentity;
        completedWeight += (itemProgress[key] ?? 0) * (itemWeights[key] ?? 1);
      }
      return (completedWeight / totalWeight).clamp(0.0, 1.0).toDouble();
    }

    void reportByteProgress() {
      final progress = aggregateProgress();
      if (progress - lastReportedProgress < .01 && progress < 1) return;
      lastReportedProgress = progress;
      if (mounted) setState(() => _operationProgress = progress);
    }

    await runTransferBatch(selected, (item) async {
      try {
        await widget.service.saveToComputer(
          item,
          widget.workspace.fromAndroid,
          onProgress: (received, total) {
            if (total == null || total <= 0) return;
            final key = item.cacheIdentity;
            final fraction = (received / total).clamp(0.0, 1.0).toDouble();
            if (fraction <= (itemProgress[key] ?? 0)) return;
            itemProgress[key] = fraction;
            reportByteProgress();
          },
        );
        copied++;
      } catch (error) {
        failures.add('${item.displayName}：$error');
      } finally {
        itemProgress[item.cacheIdentity] = 1;
        completed++;
        final progress = aggregateProgress();
        lastReportedProgress = progress;
        if (mounted) {
          setState(() {
            _operationProgress = progress;
            _operationStatus = '正在复制 $completed/${selected.length}…';
          });
        }
      }
    });
    if (!mounted) return;
    setState(() {
      _copying = false;
      _operationStatus = null;
      _operationProgress = null;
      if (batch) {
        _selectionMode = false;
        _selectedMediaKeys.clear();
      }
    });
    await _showCopyResult(selected.length, copied, failures);
  }

  Future<bool> _copyImageToClipboard(Uint8List bytes) =>
      widget.copyImageToClipboard?.call(bytes) ?? setMacosClipboardImage(bytes);

  Future<bool> _copyFileToClipboard(String path) =>
      widget.copyFileToClipboard?.call(path) ?? setDesktopClipboardFile(path);

  Future<bool> _previewFile(String path) =>
      widget.previewFile?.call(path) ?? previewDesktopFile(path);

  Future<void> _copyToClipboard(AdbMediaItem item) async {
    if (_operating || _loading || !_containsItem(item)) return;
    setState(() {
      _copying = true;
      _operationStatus = item.isImage ? '正在读取图片…' : '正在准备视频…';
      _operationProgress = null;
    });
    try {
      if (item.isImage && !Platform.isWindows) {
        Uint8List bytes;
        try {
          bytes = await widget.service.loadMediaBytes(item);
        } catch (_) {
          // If an image is too large or the direct clipboard path is not
          // available, fall back to a regular local file pasteboard item.
          final file = await widget.service.saveToCache(
            item,
            widget.workspace.fromAndroid,
          );
          if (!await _copyFileToClipboard(file.path)) {
            throw StateError('当前系统不支持写入剪贴板');
          }
          _showNotice('图片已复制到剪贴板，同时保存到 ${file.path}');
          return;
        }
        if (await _copyImageToClipboard(bytes)) {
          _showNotice('图片已复制到剪贴板，未保存到电脑');
          return;
        }
        final file = await widget.service.saveToCache(
          item,
          widget.workspace.fromAndroid,
        );
        if (!await _copyFileToClipboard(file.path)) {
          throw StateError('当前系统不支持写入剪贴板');
        }
        _showNotice('图片已复制到剪贴板，同时保存到 ${file.path}');
      } else {
        final file = await widget.service.saveToCache(
          item,
          widget.workspace.fromAndroid,
        );
        if (!await _copyFileToClipboard(file.path)) {
          throw StateError('当前系统不支持写入剪贴板');
        }
        _showNotice('${item.isImage ? '图片' : '视频'}已复制到剪贴板，同时保存到 ${file.path}');
      }
    } catch (error) {
      if (mounted) _showNotice('复制到剪贴板失败：$error');
    } finally {
      if (mounted) {
        setState(() {
          _copying = false;
          _operationStatus = null;
          _operationProgress = null;
        });
      }
    }
  }

  Future<void> _openMedia(AdbMediaItem item) async {
    if (_operating || _loading || !_containsItem(item)) return;
    setState(() {
      _openingMedia = true;
      _operationStatus = '正在准备预览…';
      _operationProgress = null;
    });
    try {
      final file = await widget.service.saveToCache(
        item,
        widget.workspace.mediaCache,
      );
      unawaited(widget.workspace.prepareMediaCache().catchError((_) {}));
      if (!await _previewFile(file.path)) {
        throw StateError('无法打开系统快速预览');
      }
    } catch (error) {
      if (mounted) _showNotice('打开媒体预览失败：$error');
    } finally {
      if (mounted) {
        setState(() {
          _openingMedia = false;
          _operationStatus = null;
          _operationProgress = null;
        });
      }
    }
  }

  Future<void> _showItemMenu(AdbMediaItem item, Offset globalPosition) async {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final position = overlay.globalToLocal(globalPosition);
    final action = await showMenu<_MediaAction>(
      context: context,
      position: RelativeRect.fromSize(position & Size.zero, overlay.size),
      items: const [
        PopupMenuItem(value: _MediaAction.copy, child: Text('复制到本机')),
        PopupMenuItem(value: _MediaAction.clipboard, child: Text('复制到剪贴板')),
        PopupMenuItem(value: _MediaAction.delete, child: Text('删除')),
      ],
    );
    if (!mounted || _operating || _loading || !_containsItem(item)) return;
    switch (action) {
      case _MediaAction.copy:
        await _copyToComputer([item]);
      case _MediaAction.clipboard:
        await _copyToClipboard(item);
      case _MediaAction.delete:
        await _deleteItem(item);
      case null:
        break;
    }
  }

  bool _containsItem(AdbMediaItem item) =>
      _items.any((current) => current.cacheIdentity == item.cacheIdentity);

  Future<void> _deleteSelectedMedia() async {
    if (_operating || _loading || !_selectionMode) return;
    final selected = _items
        .where((item) => _selectedMediaKeys.contains(item.cacheIdentity))
        .toList();
    await _deleteMedia(selected, batch: true);
  }

  Future<void> _deleteItem(AdbMediaItem item) => _deleteMedia([item]);

  Future<void> _deleteMedia(
    List<AdbMediaItem> selected, {
    bool batch = false,
  }) async {
    if (_operating || _loading || selected.isEmpty) return;
    final title = batch
        ? '删除所选图片和视频'
        : selected.single.isVideo
        ? '删除视频'
        : '删除图片';
    final imageCount = selected.where((item) => item.isImage).length;
    final message = batch
        ? '确定从手机删除选中的 ${selected.length} 项（图片 $imageCount 项，视频 ${selected.length - imageCount} 项）吗？此操作不可恢复。'
        : '确定从手机删除「${selected.single.displayName}」吗？此操作不可恢复。';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted || _operating || _loading) return;
    if (!selected.every(_containsItem)) {
      _showNotice('所选媒体已发生变化，请重新选择后删除');
      return;
    }
    setState(() {
      _deleting = true;
      _operationStatus = '正在删除 0/${selected.length}…';
      _operationProgress = 0;
    });
    final failures = <String>[];
    var deleted = 0;
    try {
      for (var index = 0; index < selected.length; index++) {
        if (!mounted) return;
        final item = selected[index];
        setState(() {
          _operationStatus =
              '正在删除 ${index + 1}/${selected.length}：${item.displayName}';
          _operationProgress = index / selected.length;
        });
        try {
          await widget.service.deleteItem(item);
          deleted++;
          if (!mounted) return;
          setState(() {
            _items = _items
                .where((current) => current.cacheIdentity != item.cacheIdentity)
                .toList();
            _selectedMediaKeys.remove(item.cacheIdentity);
            _operationProgress = (index + 1) / selected.length;
          });
        } catch (error) {
          failures.add('${item.displayName}：$error');
          if (mounted) {
            setState(() => _operationProgress = (index + 1) / selected.length);
          }
        }
      }
    } finally {
      if (mounted) {
        setState(() {
          _deleting = false;
          _operationStatus = null;
          _operationProgress = null;
          if (batch && _selectedMediaKeys.isEmpty) _selectionMode = false;
        });
      }
    }
    if (!mounted) return;
    if (failures.isEmpty) {
      _showNotice(
        batch ? '已从手机删除 $deleted 项' : '已从手机删除「${selected.single.displayName}」',
      );
    } else if (!batch) {
      _showNotice('删除失败：${failures.single}');
    } else {
      _showNotice(
        '已删除 $deleted/${selected.length} 项，失败 ${failures.length} 项。'
        '失败的媒体仍保持选中，可重试。${failures.first}',
      );
    }
  }

  Future<void> _showCopyResult(
    int total,
    int copied,
    List<String> failures,
  ) async {
    if (!mounted) return;
    final message = failures.isEmpty
        ? '复制完成：已复制 $copied/$total 个文件到 ${widget.workspace.fromAndroid.path}'
        : '已复制 $copied/$total 个文件，失败 ${failures.length} 项：${failures.first}';
    showOperationNotice(
      context,
      message,
      directory: copied > 0 ? widget.workspace.fromAndroid.path : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final imageCount = _items.where((item) => item.isImage).length;
    final videoCount = _items.length - imageCount;
    final mediaType = switch (_filter) {
      _MediaFilter.all => null,
      _MediaFilter.image => AdbMediaType.image,
      _MediaFilter.video => AdbMediaType.video,
    };
    final visibleItems = filterAdbMedia(_items, type: mediaType);
    final summary =
        _operationStatus ??
        (_deleting
            ? '正在从手机删除…'
            : '共 ${_items.length} 项 · 图片 $imageCount · 视频 $videoCount');

    return Padding(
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
                      '手机相册',
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 5),
                    Text(
                      summary,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      Platform.isWindows
                          ? '双击使用默认应用打开 · 右键复制到剪贴板/本机或删除'
                          : '双击使用系统 Quick Look 预览 · 右键复制到剪贴板/本机或删除',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant.withValues(alpha: .8),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SegmentedButton<_MediaFilter>(
                    showSelectedIcon: false,
                    segments: const [
                      ButtonSegment<_MediaFilter>(
                        value: _MediaFilter.all,
                        label: Text('全部', key: Key('media-filter-all')),
                      ),
                      ButtonSegment<_MediaFilter>(
                        value: _MediaFilter.image,
                        label: Text('图片', key: Key('media-filter-images')),
                      ),
                      ButtonSegment<_MediaFilter>(
                        value: _MediaFilter.video,
                        label: Text('视频', key: Key('media-filter-videos')),
                      ),
                    ],
                    selected: {_filter},
                    onSelectionChanged: (selection) {
                      if (!_operating && selection.isNotEmpty) {
                        setState(() => _filter = selection.first);
                      }
                    },
                  ),
                  OutlinedButton.icon(
                    key: const Key('media-select-mode'),
                    onPressed: _operating || (!_selectionMode && _items.isEmpty)
                        ? null
                        : _toggleSelectionMode,
                    icon: Icon(
                      _selectionMode ? Icons.close : Icons.checklist,
                      size: 17,
                    ),
                    label: Text(_selectionMode ? '退出多选' : '多选'),
                  ),
                  IconButton(
                    tooltip: '刷新相册',
                    onPressed: _loading || _operating
                        ? null
                        : () => _loadMedia(force: true),
                    style: IconButton.styleFrom(
                      backgroundColor: colors.surfaceContainerLow,
                      side: BorderSide(color: colors.outlineVariant),
                    ),
                    icon: _loading && _loaded
                        ? const SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh, size: 19),
                  ),
                ],
              ),
            ],
          ),
          if (_operationStatus != null) ...[
            const SizedBox(height: 12),
            LinearProgressIndicator(
              key: const Key('media-operation-progress'),
              value: _operationProgress,
            ),
          ],
          if (_selectionMode) ...[
            const SizedBox(height: 12),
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
                    '已选择 ${_selectedMediaKeys.length} 项',
                    key: const Key('media-selected-count'),
                    style: Theme.of(context).textTheme.labelLarge
                        ?.copyWith(color: colors.onPrimaryContainer),
                  ),
                  TextButton.icon(
                    key: const Key('media-delete-selected'),
                    style: TextButton.styleFrom(foregroundColor: colors.error),
                    onPressed:
                        _loading || _operating || _selectedMediaKeys.isEmpty
                        ? null
                        : _deleteSelectedMedia,
                    icon: const Icon(Icons.delete_outline, size: 17),
                    label: const Text('删除'),
                  ),
                  FilledButton.icon(
                    key: const Key('media-copy-selected'),
                    onPressed:
                        _loading || _operating || _selectedMediaKeys.isEmpty
                        ? null
                        : _copySelectedToComputer,
                    icon: const Icon(Icons.download_outlined, size: 17),
                    label: Text(_copying ? '正在复制…' : '复制到本机'),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          Expanded(child: _buildBody(visibleItems)),
        ],
      ),
    );
  }

  Widget _buildBody(List<AdbMediaItem> visibleItems) {
    if (!_loaded && _loading) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 12),
            Text('正在读取手机相册…'),
          ],
        ),
      );
    }
    if (!_loaded && _error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 42),
            const SizedBox(height: 12),
            Text(_error!, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: () => _loadMedia(force: true),
              icon: const Icon(Icons.refresh),
              label: const Text('重试'),
            ),
          ],
        ),
      );
    }
    if (_items.isEmpty) {
      return const Center(child: Text('手机相册中暂无图片或视频'));
    }
    if (visibleItems.isEmpty) {
      final message = switch (_filter) {
        _MediaFilter.all => '手机相册中暂无图片或视频',
        _MediaFilter.image => '暂无图片',
        _MediaFilter.video => '暂无视频',
      };
      return Center(child: Text(message));
    }
    final indexByKey = {
      for (var index = 0; index < visibleItems.length; index++)
        visibleItems[index].cacheIdentity: index,
    };
    return GridView.builder(
      key: const Key('media-grid'),
      findChildIndexCallback: (key) =>
          indexByKey[(key as ValueKey<String>).value],
      padding: const EdgeInsets.only(top: 4, bottom: 12),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 270,
        mainAxisExtent: 238,
        crossAxisSpacing: 14,
        mainAxisSpacing: 14,
      ),
      itemCount: visibleItems.length,
      itemBuilder: (context, index) {
        final item = visibleItems[index];
        return _MediaCard(
          key: ValueKey(item.cacheIdentity),
          item: item,
          service: widget.service,
          selectionMode: _selectionMode,
          selected: _selectedMediaKeys.contains(item.cacheIdentity),
          onSelect: !_operating && _selectionMode
              ? () => _toggleMediaSelection(item)
              : null,
          onMenu: !_selectionMode && !_operating && !_loading
              ? (position) => _showItemMenu(item, position)
              : null,
          onDoubleTap: !_selectionMode && !_operating && !_loading
              ? () => _openMedia(item)
              : null,
        );
      },
    );
  }
}

class _MediaCard extends StatefulWidget {
  const _MediaCard({
    required super.key,
    required this.item,
    required this.service,
    required this.selectionMode,
    required this.selected,
    required this.onSelect,
    required this.onMenu,
    required this.onDoubleTap,
  });

  final AdbMediaItem item;
  final AdbMediaService service;
  final bool selectionMode;
  final bool selected;
  final VoidCallback? onSelect;
  final ValueChanged<Offset>? onMenu;
  final VoidCallback? onDoubleTap;

  @override
  State<_MediaCard> createState() => _MediaCardState();
}

class _MediaCardState extends State<_MediaCard> {
  // Keep the same future across parent rebuilds. Even a cached thumbnail
  // returns a new future, which would otherwise flash a loading placeholder.
  late Future<Uint8List?> _thumbnail = widget.service.loadThumbnail(
    widget.item,
  );

  @override
  void didUpdateWidget(covariant _MediaCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.service != widget.service) {
      _thumbnail = widget.service.loadThumbnail(widget.item);
    }
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final selected = widget.selected;
    final colors = Theme.of(context).colorScheme;
    return Card(
      key: ValueKey('media-card-${item.type.name}-${item.id}'),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: selected
            ? BorderSide(color: colors.primary, width: 1.8)
            : BorderSide(color: colors.outlineVariant),
      ),
      child: InkWell(
        onTap: widget.onSelect,
        onDoubleTap: widget.onDoubleTap,
        onSecondaryTapUp: widget.onMenu == null
            ? null
            : (details) => widget.onMenu?.call(details.globalPosition),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  FutureBuilder<Uint8List?>(
                    future: _thumbnail,
                    builder: (context, snapshot) {
                      final bytes = snapshot.data;
                      if (snapshot.connectionState == ConnectionState.done &&
                          bytes != null) {
                        return Image.memory(
                          bytes,
                          key: ValueKey(
                            'media-thumbnail-${item.type.name}-${item.id}',
                          ),
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) =>
                              _MediaThumbnailPlaceholder(item: item),
                        );
                      }
                      return _MediaThumbnailPlaceholder(
                        item: item,
                        loading:
                            snapshot.connectionState != ConnectionState.done,
                      );
                    },
                  ),
                  if (selected)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: ColoredBox(
                          color: colors.primary.withValues(alpha: 0.12),
                        ),
                      ),
                    ),
                  if (widget.selectionMode)
                    Positioned(
                      left: 8,
                      top: 8,
                      child: DecoratedBox(
                        decoration: const BoxDecoration(
                          color: Colors.black54,
                          shape: BoxShape.circle,
                        ),
                        child: IgnorePointer(
                          child: Checkbox(
                            key: ValueKey(
                              'media-select-${item.type.name}-${item.id}',
                            ),
                            value: selected,
                            onChanged: (_) {},
                            activeColor: colors.primary,
                            checkColor: colors.onPrimary,
                            side: const BorderSide(
                              color: Colors.white,
                              width: 2,
                            ),
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                      ),
                    ),
                  if (item.isVideo)
                    Center(
                      child: Container(
                        width: 42,
                        height: 42,
                        decoration: const BoxDecoration(
                          color: Colors.black54,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.play_arrow_rounded,
                          color: Colors.white,
                          size: 30,
                        ),
                      ),
                    ),
                  if (item.isVideo && item.duration != null)
                    Positioned(
                      right: 8,
                      bottom: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.72),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          _formatDuration(item.duration!),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 3),
                  Text(
                    _mediaDetails(item),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    item.dateAdded == null
                        ? '日期未知'
                        : _formatDate(item.dateAdded!),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall
                        ?.copyWith(color: colors.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MediaThumbnailPlaceholder extends StatelessWidget {
  const _MediaThumbnailPlaceholder({required this.item, this.loading = false});

  final AdbMediaItem item;
  final bool loading;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ColoredBox(
      color: colors.surfaceContainerHighest,
      child: Center(
        child: loading
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Icon(
                item.isVideo ? Icons.videocam_outlined : Icons.image_outlined,
                size: 34,
                color: colors.onSurfaceVariant,
              ),
      ),
    );
  }
}

String _mediaDetails(AdbMediaItem item) {
  final parts = <String>[];
  if (item.width != null && item.height != null) {
    parts.add('${item.width}×${item.height}');
  }
  if (item.sizeBytes > 0) {
    parts.add(_formatBytes(item.sizeBytes));
  }
  if (parts.isEmpty) return item.isVideo ? '视频' : '图片';
  return parts.join(' · ');
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
  return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}

String _formatDuration(Duration duration) {
  final totalSeconds = duration.inSeconds;
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  String two(int value) => value.toString().padLeft(2, '0');
  if (hours > 0) return '$hours:${two(minutes)}:${two(seconds)}';
  return '${two(minutes)}:${two(seconds)}';
}

String _formatDate(DateTime value) {
  String two(int number) => number.toString().padLeft(2, '0');
  return '${value.year}-${two(value.month)}-${two(value.day)} '
      '${two(value.hour)}:${two(value.minute)}';
}
