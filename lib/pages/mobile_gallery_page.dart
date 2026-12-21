import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../services/adb_media_service.dart';
import '../services/mobile_link_client.dart';

class MobileGalleryPage extends StatefulWidget {
  const MobileGalleryPage({
    super.key,
    required this.platform,
    required this.onBack,
    required this.onTransfer,
    required this.transferring,
    required this.onProgress,
  });
  final MobilePlatform platform;
  final VoidCallback onBack, onProgress;
  final Future<bool> Function(List<AdbMediaItem>) onTransfer;
  final bool transferring;

  @override
  State<MobileGalleryPage> createState() => _MobileGalleryPageState();
}

class _MobileGalleryPageState extends State<MobileGalleryPage> {
  Set<String> _selected = {};
  List<AdbMediaItem> _items = [], _images = [], _videos = [];
  bool _loading = true, _submitting = false;
  String? _error;
  String _access = 'denied';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final access = await widget.platform.requestMediaPermission();
      if (access == 'denied') throw StateError('需要允许读取手机图片和视频');
      final items = await widget.platform.listMedia();
      if (!mounted) return;
      setState(() {
        _access = access;
        _items = items;
        _selected = _selected.intersection(
          items.map((item) => item.contentUri).toSet(),
        );
        _images = items.where((item) => item.isImage).toList();
        _videos = items.where((item) => item.isVideo).toList();
      });
    } catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _updateSelection(Set<String> next) {
    if (next.length == _selected.length && next.containsAll(_selected)) return;
    setState(() => _selected = next);
  }

  void _toggleSelection(String uri) {
    final next = Set<String>.of(_selected);
    if (!next.remove(uri)) next.add(uri);
    _updateSelection(next);
  }

  Future<void> _send() async {
    if (_selected.isEmpty || widget.transferring || _submitting) return;
    setState(() => _submitting = true);
    try {
      final selected = _items
          .where((item) => _selected.contains(item.contentUri))
          .toList();
      if (await widget.onTransfer(selected) && mounted) {
        setState(() => _selected = {});
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Widget _mediaGrid(String page, List<AdbMediaItem> items) => _MobileMediaGrid(
    key: ValueKey('mobile-media-$page'),
    platform: widget.platform,
    items: items,
    selected: _selected,
    onSelectionChanged: _updateSelection,
    onToggle: _toggleSelection,
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            tooltip: '返回主页',
            onPressed: widget.onBack,
          ),
          title: const Text('传输图片/视频'),
          bottom: const TabBar(
            key: Key('mobile-media-tabs'),
            tabs: [
              Tab(text: '全部'),
              Tab(text: '图片'),
              Tab(text: '视频'),
            ],
          ),
        ),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 9),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: _selected.isEmpty
                          ? theme.colorScheme.surfaceContainerLow
                          : theme.colorScheme.primaryContainer.withValues(
                              alpha: .55,
                            ),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: _selected.isEmpty
                            ? theme.colorScheme.outlineVariant
                            : theme.colorScheme.primary.withValues(alpha: .35),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.touch_app_outlined,
                          size: 17,
                          color: _selected.isEmpty
                              ? theme.colorScheme.onSurfaceVariant
                              : theme.colorScheme.onPrimaryContainer,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '已选择 ${_selected.length} 项 · 长按拖动可连续选择',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: _selected.isEmpty
                                  ? theme.colorScheme.onSurfaceVariant
                                  : theme.colorScheme.onPrimaryContainer,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_access == 'partial')
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: TextButton.icon(
                        onPressed: _loading ? null : _load,
                        icon: const Icon(Icons.photo_library_outlined, size: 16),
                        label: const Text('仅能访问部分照片，管理读取权限'),
                      ),
                    ),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(_error!, textAlign: TextAlign.center),
                            const SizedBox(height: 12),
                            FilledButton(
                              onPressed: _load,
                              child: const Text('重新申请权限/加载'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : TabBarView(
                      key: const Key('mobile-media-pager'),
                      children: [
                        _mediaGrid('all', _items),
                        _mediaGrid('images', _images),
                        _mediaGrid('videos', _videos),
                      ],
                    ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: widget.transferring
                      ? FilledButton.icon(
                          onPressed: widget.onProgress,
                          icon: const Icon(Icons.sync),
                          label: const Text('查看传输进度'),
                        )
                      : FilledButton.icon(
                          key: const Key('mobile-send-media'),
                          onPressed: _selected.isEmpty || _submitting
                              ? null
                              : _send,
                          icon: const Icon(Icons.send),
                          label: Text('输出到电脑 (${_selected.length})'),
                        ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// Each tab owns its scroll position and active range-selection gesture. The
// selection itself belongs to the gallery so it stays consistent across tabs.
class _MobileMediaGrid extends StatefulWidget {
  const _MobileMediaGrid({
    super.key,
    required this.platform,
    required this.items,
    required this.selected,
    required this.onSelectionChanged,
    required this.onToggle,
  });

  final MobilePlatform platform;
  final List<AdbMediaItem> items;
  final Set<String> selected;
  final ValueChanged<Set<String>> onSelectionChanged;
  final ValueChanged<String> onToggle;

  @override
  State<_MobileMediaGrid> createState() => _MobileMediaGridState();
}

class _MobileMediaGridState extends State<_MobileMediaGrid>
    with AutomaticKeepAliveClientMixin<_MobileMediaGrid> {
  final _scroll = ScrollController();
  final _gridKey = GlobalKey();
  int _columns = 3;
  double _cell = 100;
  static const _gap = 8.0;
  static const _padding = 10.0;
  Offset? _dragPosition;
  int? _anchor;
  bool _adding = true;
  Set<String> _beforeDrag = {};
  Timer? _autoScroll;

  @override
  bool get wantKeepAlive => true;

  @override
  void didUpdateWidget(covariant _MobileMediaGrid oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.items != widget.items) _stopDrag();
  }

  @override
  void dispose() {
    _stopDrag();
    _scroll.dispose();
    super.dispose();
  }

  int? _indexAt(Offset global, {bool clamp = false}) {
    final box = _gridKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !_scroll.hasClients || widget.items.isEmpty) return null;
    final local = box.globalToLocal(global);
    if (!clamp &&
        (local.dx < 0 ||
            local.dx > box.size.width ||
            local.dy < 0 ||
            local.dy >= box.size.height)) {
      return null;
    }
    final x = local.dx.clamp(_padding, box.size.width - _padding) - _padding;
    final y =
        local.dy.clamp(0.0, box.size.height - 1) + _scroll.offset - _padding;
    final column = (x / (_cell + _gap)).floor().clamp(0, _columns - 1);
    final row = (y / (_cell + _gap)).floor().clamp(0, widget.items.length);
    final index = row * _columns + column;
    if (index >= widget.items.length) {
      return clamp ? widget.items.length - 1 : null;
    }
    return index;
  }

  void _beginDrag(Offset at) {
    final index = _indexAt(at);
    if (index == null) return;
    _anchor = index;
    _beforeDrag = Set.of(widget.selected);
    _adding = !widget.selected.contains(widget.items[index].contentUri);
    _dragTo(at);
    _autoScroll?.cancel();
    _autoScroll = Timer.periodic(const Duration(milliseconds: 40), (_) {
      final position = _dragPosition;
      final box = _gridKey.currentContext?.findRenderObject() as RenderBox?;
      if (position == null || box == null || !_scroll.hasClients) return;
      final y = box.globalToLocal(position).dy;
      final edge = 44.0;
      final delta = y < edge
          ? -12.0
          : y > box.size.height - edge
          ? 12.0
          : 0.0;
      if (delta == 0) return;
      final next = (_scroll.offset + delta).clamp(
        0.0,
        _scroll.position.maxScrollExtent,
      );
      if (next != _scroll.offset) {
        _scroll.jumpTo(next);
        _dragTo(position);
      }
    });
  }

  void _dragTo(Offset at) {
    final anchor = _anchor;
    if (anchor == null) return;
    _dragPosition = at;
    final index = _indexAt(at, clamp: true);
    if (index == null) return;
    final start = anchor < index ? anchor : index;
    final end = anchor < index ? index : anchor;
    final range = widget.items
        .getRange(start, end + 1)
        .map((item) => item.contentUri);
    final next = Set<String>.of(_beforeDrag);
    if (_adding) {
      next.addAll(range);
    } else {
      next.removeAll(range);
    }
    widget.onSelectionChanged(next);
  }

  void _stopDrag() {
    _autoScroll?.cancel();
    _autoScroll = null;
    _anchor = null;
    _dragPosition = null;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (widget.items.isEmpty) {
      return const Center(child: Text('没有可显示的图片或视频'));
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        _columns = (constraints.maxWidth / 120).floor().clamp(3, 6);
        _cell =
            (constraints.maxWidth - _padding * 2 - _gap * (_columns - 1)) /
            _columns;
        return GestureDetector(
          key: _gridKey,
          behavior: HitTestBehavior.opaque,
          // Regular horizontal swipes belong to TabBarView. A long press
          // claims the gesture for range selection before the drag begins.
          onLongPressStart: (d) => _beginDrag(d.globalPosition),
          onLongPressMoveUpdate: (d) => _dragTo(d.globalPosition),
          onLongPressEnd: (_) => _stopDrag(),
          onLongPressCancel: _stopDrag,
          child: GridView.builder(
            controller: _scroll,
            padding: const EdgeInsets.all(_padding),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: _columns,
              mainAxisSpacing: _gap,
              crossAxisSpacing: _gap,
            ),
            itemCount: widget.items.length,
            itemBuilder: (context, index) {
              final item = widget.items[index];
              return _MobileMediaTile(
                key: ValueKey(item.cacheIdentity),
                item: item,
                platform: widget.platform,
                selected: widget.selected.contains(item.contentUri),
                onTap: () => widget.onToggle(item.contentUri),
              );
            },
          ),
        );
      },
    );
  }
}

class _MobileMediaTile extends StatefulWidget {
  const _MobileMediaTile({
    super.key,
    required this.item,
    required this.platform,
    required this.selected,
    required this.onTap,
  });
  final AdbMediaItem item;
  final MobilePlatform platform;
  final bool selected;
  final VoidCallback onTap;
  @override
  State<_MobileMediaTile> createState() => _MobileMediaTileState();
}

class _MobileMediaTileState extends State<_MobileMediaTile> {
  late final Future<Uint8List?> _thumb = widget.platform.thumbnail(widget.item);
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      label: widget.item.displayName,
      selected: widget.selected,
      button: true,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        decoration: BoxDecoration(
          color: colors.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: widget.selected ? colors.primary : colors.outlineVariant,
            width: widget.selected ? 1.8 : 1,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: GestureDetector(
          onTap: widget.onTap,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(
              color: colors.surfaceContainerHighest,
              child: FutureBuilder<Uint8List?>(
                future: _thumb,
                builder: (context, snapshot) {
                  final data = snapshot.data;
                  return data == null
                      ? Icon(
                          widget.item.isVideo
                              ? Icons.videocam_outlined
                              : Icons.image_outlined,
                          color: colors.onSurfaceVariant,
                          size: 30,
                        )
                      : Image.memory(
                          data,
                          fit: BoxFit.cover,
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) =>
                              const Icon(Icons.broken_image_outlined),
                        );
                },
              ),
            ),
            if (widget.selected)
              ColoredBox(color: colors.primary.withValues(alpha: .25)),
            Positioned(
              top: 5,
              right: 5,
              child: DecoratedBox(
                decoration: const BoxDecoration(
                  color: Colors.black54,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  widget.selected
                      ? Icons.check_circle
                      : Icons.radio_button_unchecked,
                  color: widget.selected
                      ? Colors.lightBlueAccent
                      : Colors.white,
                  size: 24,
                ),
              ),
            ),
            if (widget.item.isVideo)
              const Positioned(
                top: 5,
                left: 5,
                child: Icon(Icons.videocam, color: Colors.white, size: 20),
              ),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: ColoredBox(
                color: Colors.black54,
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: Text(
                    widget.item.displayName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 10, color: Colors.white),
                  ),
                ),
              ),
            ),
            ],
          ),
        ),
      ),
    );
  }
}
