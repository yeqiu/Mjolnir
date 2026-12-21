import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart'
    show kPrimaryMouseButton, kSecondaryMouseButton;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mjolnir/pages/media_gallery_view.dart';
import 'package:mjolnir/services/adb_media_service.dart';
import 'package:mjolnir/services/mjolnir_workspace.dart';

const _photo = AdbMediaItem(
  id: '14',
  displayName: 'photo.png',
  mimeType: 'image/png',
  type: AdbMediaType.image,
  sizeBytes: 100,
  dateAddedSeconds: 20,
);
const _video = AdbMediaItem(
  id: '15',
  displayName: 'movie.mp4',
  mimeType: 'video/mp4',
  type: AdbMediaType.video,
  sizeBytes: 200,
  dateAddedSeconds: 10,
);

class _GalleryService extends AdbMediaService {
  _GalleryService() : super(adbPath: 'unused', serial: 'test');

  List<AdbMediaItem> items = [_photo, _video];
  final thumbnail = File('test/fixtures/sample_image.png').readAsBytesSync();
  final thumbnailRequests = <String>[];
  final copied = <AdbMediaItem>[];
  final cached = <AdbMediaItem>[];
  final clipboardImages = <Uint8List>[];
  final clipboardFiles = <String>[];
  final previewedFiles = <String>[];
  final deleted = <AdbMediaItem>[];
  Completer<List<AdbMediaItem>>? pendingRefresh;
  Completer<void>? copyGate;
  Completer<void>? deleteGate;
  bool failDelete = false;
  final deleteFailures = <AdbMediaItem>{};

  @override
  Future<List<AdbMediaItem>> loadLibrary() async =>
      pendingRefresh?.future ?? List.of(items);

  @override
  Future<Uint8List?> loadThumbnail(AdbMediaItem item) async {
    thumbnailRequests.add(item.contentUri);
    return thumbnail;
  }

  @override
  Future<File> saveToComputer(
    AdbMediaItem item,
    Directory destination, {
    MediaDownloadProgress? onProgress,
    MediaDownloadCancelToken? cancelToken,
  }) async {
    copied.add(item);
    onProgress?.call(1, 2);
    if (copyGate case final gate?) await gate.future;
    return File('${destination.path}/${item.displayName}');
  }

  @override
  Future<File> saveToCache(
    AdbMediaItem item,
    Directory destination, {
    MediaDownloadProgress? onProgress,
    MediaDownloadCancelToken? cancelToken,
  }) async {
    cached.add(item);
    return File('${destination.path}/${item.displayName}');
  }

  @override
  Future<Uint8List> loadMediaBytes(
    AdbMediaItem item, {
    int maxBytes = 128 * 1024 * 1024,
  }) async {
    return thumbnail;
  }

  @override
  Future<void> deleteItem(AdbMediaItem item) async {
    if (failDelete || deleteFailures.contains(item)) {
      throw StateError('permission denied');
    }
    if (deleteGate case final gate?) await gate.future;
    deleted.add(item);
    items.removeWhere((current) => current.contentUri == item.contentUri);
  }
}

void main() {
  late Directory temp;
  late MjolnirWorkspace workspace;
  late _GalleryService service;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('mjolnir-gallery-widget-');
    workspace = await MjolnirWorkspace.create(temp);
    service = _GalleryService();
  });
  tearDown(() async => temp.delete(recursive: true));

  Widget gallery() => MaterialApp(
    home: Scaffold(
      body: MediaGalleryView(
        active: true,
        service: service,
        workspace: workspace,
        copyImageToClipboard: (bytes) async {
          service.clipboardImages.add(bytes);
          return true;
        },
        copyFileToClipboard: (path) async {
          service.clipboardFiles.add(path);
          return true;
        },
        previewFile: (path) async {
          service.previewedFiles.add(path);
          return true;
        },
      ),
    ),
  );

  Future<void> openGallery(WidgetTester tester) async {
    await tester.pumpWidget(gallery());
    await tester.pumpAndSettle();
  }

  Future<void> openMenu(WidgetTester tester, String filename) async {
    await tester.tap(
      find.text(filename),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pumpAndSettle();
    expect(find.text('复制到本机'), findsOneWidget);
    expect(find.text('复制到剪贴板'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);
  }

  testWidgets(
    'refresh and parent rebuild keep loaded thumbnails and card positions',
    (tester) async {
      await openGallery(tester);
      expect(find.byKey(const Key('media-search-field')), findsNothing);
      expect(find.byKey(const Key('media-filter-all')), findsOneWidget);
      final photoThumb = find.byKey(const ValueKey('media-thumbnail-image-14'));
      final videoThumb = find.byKey(const ValueKey('media-thumbnail-video-15'));
      expect(photoThumb, findsOneWidget);
      expect(videoThumb, findsOneWidget);
      final oldThumbnail = tester.element(photoThumb);
      final oldPosition = tester.getTopLeft(photoThumb);
      final oldRequests = service.thumbnailRequests.toList();

      // Periodic device status updates rebuild the parent, not the gallery data.
      await tester.pumpWidget(gallery());
      expect(photoThumb, findsOneWidget);
      expect(tester.element(photoThumb), same(oldThumbnail));
      expect(service.thumbnailRequests, oldRequests);

      final refresh = Completer<List<AdbMediaItem>>();
      service.pendingRefresh = refresh;
      await tester.tap(find.byTooltip('刷新相册'));
      await tester.pump();
      expect(photoThumb, findsOneWidget);
      expect(videoThumb, findsOneWidget);
      expect(tester.getTopLeft(photoThumb), oldPosition);
      refresh.complete([_photo, _video]);
      await tester.pump();
      expect(photoThumb, findsOneWidget);
      expect(tester.element(photoThumb), same(oldThumbnail));
      expect(tester.getTopLeft(photoThumb), oldPosition);
      expect(service.thumbnailRequests, oldRequests);

      // Refreshing a failed connection must leave the old grid in place.
      service.pendingRefresh = Completer<List<AdbMediaItem>>();
      await tester.tap(find.byTooltip('刷新相册'));
      await tester.pump();
      service.pendingRefresh!.completeError(StateError('connection lost'));
      await tester.pump();
      expect(photoThumb, findsOneWidget);
      expect(tester.getTopLeft(photoThumb), oldPosition);
      expect(service.thumbnailRequests, oldRequests);
    },
  );

  testWidgets(
    'refresh while scrolled preserves the viewport and thumbnail requests',
    (tester) async {
      service.items = [
        for (var index = 0; index < 50; index++)
          AdbMediaItem(
            id: '${index + 100}',
            displayName: 'photo_$index.png',
            mimeType: 'image/png',
            type: AdbMediaType.image,
            sizeBytes: 100,
            dateAddedSeconds: 100 - index,
          ),
      ];
      await openGallery(tester);
      final grid = find.byKey(const Key('media-grid'));
      await tester.drag(grid, const Offset(0, -720));
      await tester.pumpAndSettle();
      final scrollable = find.descendant(
        of: grid,
        matching: find.byType(Scrollable),
      );
      final position = tester.state<ScrollableState>(scrollable).position;
      final offset = position.pixels;
      expect(offset, greaterThan(0));
      final requests = List.of(service.thumbnailRequests);
      final refresh = Completer<List<AdbMediaItem>>();
      service.pendingRefresh = refresh;
      await tester.tap(find.byTooltip('刷新相册'));
      await tester.pump();
      expect(position.pixels, offset);
      refresh.complete(List.of(service.items));
      await tester.pumpAndSettle();
      expect(
        tester.state<ScrollableState>(scrollable).position,
        same(position),
      );
      expect(position.pixels, offset);
      expect(service.thumbnailRequests, requests);
    },
  );

  testWidgets('only right-click opens the single photo and video copy menu', (
    tester,
  ) async {
    await openGallery(tester);
    for (final item in [_photo, _video]) {
      await tester.tap(
        find.text(item.displayName),
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(find.text('复制到本机'), findsNothing);
      expect(find.text('删除'), findsNothing);
      expect(find.text('多选'), findsOneWidget);

      await openMenu(tester, item.displayName);
      await tester.tap(find.text('复制到本机'));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.textContaining('复制完成：已复制 1/1 个文件'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      ScaffoldMessenger.of(tester.element(find.byType(MediaGalleryView)))
          .removeCurrentSnackBar();
      await tester.pumpAndSettle();
      expect(service.copied.last, item);
      expect(find.text('多选'), findsOneWidget);
    }
    expect(service.copied, [_photo, _video]);
  });

  testWidgets(
    'single-item delete requires confirmation and preserves other thumbnails',
    (tester) async {
      await openGallery(tester);
      await openMenu(tester, _photo.displayName);
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(find.text('删除图片'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(service.deleted, isEmpty);
      expect(find.text(_photo.displayName), findsOneWidget);

      final videoThumb = find.byKey(const ValueKey('media-thumbnail-video-15'));
      final videoElement = tester.element(videoThumb);
      await openMenu(tester, _photo.displayName);
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('删除'),
        ),
      );
      await tester.pumpAndSettle();
      expect(service.deleted, [_photo]);
      expect(find.text(_photo.displayName), findsNothing);
      expect(find.text(_video.displayName), findsOneWidget);
      expect(tester.element(videoThumb), same(videoElement));
      expect(find.text('共 1 项 · 图片 0 · 视频 1'), findsOneWidget);
      expect(service.thumbnailRequests, [_photo.contentUri, _video.contentUri]);

      await openMenu(tester, _video.displayName);
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(find.text('删除视频'), findsOneWidget);
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('删除'),
        ),
      );
      await tester.pumpAndSettle();
      expect(service.deleted, [_photo, _video]);
      expect(find.text('手机相册中暂无图片或视频'), findsOneWidget);
    },
  );

  testWidgets('failed delete leaves the item and reports error', (
    tester,
  ) async {
    service.failDelete = true;
    await openGallery(tester);
    await openMenu(tester, _video.displayName);
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('删除')),
    );
    await tester.pumpAndSettle();
    expect(find.text(_video.displayName), findsOneWidget);
    expect(find.textContaining('删除失败'), findsOneWidget);
    expect(service.deleted, isEmpty);
  });

  testWidgets(
    'multi-select has no select-all, and clicking only toggles selection',
    (tester) async {
      await openGallery(tester);
      await tester.tap(find.byKey(const Key('media-select-mode')));
      await tester.pumpAndSettle();
      expect(find.text('全选当前'), findsNothing);
      expect(find.byKey(const Key('media-select-all')), findsNothing);
      await tester.tap(
        find.text(_photo.displayName),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(find.text('删除'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('已选择 1 项'), findsOneWidget);
      await tester.tap(
        find.text(_video.displayName),
        kind: PointerDeviceKind.mouse,
        buttons: kSecondaryMouseButton,
      );
      await tester.pumpAndSettle();
      // Right-click does not open the single-item menu while selecting.
      expect(find.text('复制到本机'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('已选择 1 项'), findsOneWidget);
      await tester.tap(
        find.text(_video.displayName),
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      expect(find.text('已选择 2 项'), findsOneWidget);
      await tester.tap(find.byKey(const Key('media-copy-selected')));
      await tester.pumpAndSettle();
      expect(find.textContaining('已复制 2/2 个文件到'), findsOneWidget);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(service.copied, [_photo, _video]);
    },
  );

  testWidgets(
    'clipboard menu and double click open the appropriate media action',
    (tester) async {
      await openGallery(tester);
      await openMenu(tester, _photo.displayName);
      await tester.tap(find.text('复制到剪贴板'));
      await tester.pumpAndSettle();
      expect(service.clipboardImages, hasLength(1));
      expect(service.copied, isEmpty);
      expect(find.text('图片已复制到剪贴板，未保存到电脑'), findsOneWidget);

      ScaffoldMessenger.of(tester.element(find.byType(MediaGalleryView)))
          .removeCurrentSnackBar();
      await tester.tap(
        find.text(_photo.displayName),
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryMouseButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.text(_photo.displayName),
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryMouseButton,
      );
      await tester.pumpAndSettle();

      await tester.tap(
        find.text(_video.displayName),
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryMouseButton,
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.text(_video.displayName),
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryMouseButton,
      );
      await tester.pumpAndSettle();
      expect(service.previewedFiles, hasLength(2));

      await openMenu(tester, _video.displayName);
      await tester.tap(find.text('复制到剪贴板'));
      await tester.pumpAndSettle();
      expect(service.clipboardFiles, hasLength(1));
      expect(service.cached, [_photo, _video, _video]);
    },
  );

  testWidgets('batch delete confirms exact selection across filters', (
    tester,
  ) async {
    const unselected = AdbMediaItem(
      id: '16',
      displayName: 'keep.png',
      mimeType: 'image/png',
      type: AdbMediaType.image,
      sizeBytes: 100,
      dateAddedSeconds: 5,
    );
    service.items.add(unselected);
    await openGallery(tester);
    await tester.tap(find.byKey(const Key('media-select-mode')));
    await tester.pumpAndSettle();
    final delete = find.byKey(const Key('media-delete-selected'));
    expect(find.text('清空'), findsNothing);
    expect(tester.widget<TextButton>(delete).onPressed, isNull);

    await tester.tap(find.text(_photo.displayName));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('media-filter-videos')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(_video.displayName));
    await tester.pumpAndSettle();
    expect(find.text('已选择 2 项'), findsOneWidget);
    await tester.tap(delete);
    await tester.pumpAndSettle();
    expect(find.text('删除所选图片和视频'), findsOneWidget);
    expect(find.textContaining('图片 1 项，视频 1 项'), findsOneWidget);
    expect(find.textContaining('此操作不可恢复'), findsOneWidget);
    expect(service.deleted, isEmpty);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(service.deleted, isEmpty);
    expect(find.text('已选择 2 项'), findsOneWidget);

    await tester.tap(find.byKey(const Key('media-filter-all')));
    await tester.pumpAndSettle();
    final keepThumb = find.byKey(const ValueKey('media-thumbnail-image-16'));
    final keepElement = tester.element(keepThumb);
    await tester.tap(delete);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('删除')),
    );
    await tester.pumpAndSettle();
    expect(service.deleted, [_photo, _video]);
    expect(service.items, [unselected]);
    expect(find.text(_photo.displayName), findsNothing);
    expect(find.text(_video.displayName), findsNothing);
    expect(find.text(unselected.displayName), findsOneWidget);
    expect(tester.element(keepThumb), same(keepElement));
    expect(find.text('已从手机删除 2 项'), findsOneWidget);
    expect(find.text('多选'), findsOneWidget);
  });

  testWidgets('batch delete keeps failed items selected for retry', (
    tester,
  ) async {
    service.deleteFailures.add(_photo);
    await openGallery(tester);
    await tester.tap(find.byKey(const Key('media-select-mode')));
    await tester.pumpAndSettle();
    for (final item in [_photo, _video]) {
      await tester.tap(find.text(item.displayName));
      await tester.pumpAndSettle();
    }
    final delete = find.byKey(const Key('media-delete-selected'));
    await tester.tap(delete);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('删除')),
    );
    await tester.pumpAndSettle();
    expect(service.deleted, [_video]);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.textContaining('已删除 1/2 项，失败 1 项。'), findsOneWidget);
    expect(find.textContaining('permission denied'), findsOneWidget);
    ScaffoldMessenger.of(tester.element(find.byType(MediaGalleryView)))
        .removeCurrentSnackBar();
    await tester.pumpAndSettle();
    expect(find.text(_photo.displayName), findsOneWidget);
    expect(find.text(_video.displayName), findsNothing);
    expect(find.text('已选择 1 项'), findsOneWidget);

    service.deleteFailures.clear();
    await tester.tap(delete);
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('删除')),
    );
    await tester.pumpAndSettle();
    expect(service.deleted, [_video, _photo]);
    expect(find.text('手机相册中暂无图片或视频'), findsOneWidget);
  });

  testWidgets('batch delete shows a non-modal top progress bar', (
    tester,
  ) async {
    service.deleteGate = Completer<void>();
    await openGallery(tester);
    await tester.tap(find.byKey(const Key('media-select-mode')));
    await tester.pumpAndSettle();
    for (final item in [_photo, _video]) {
      await tester.tap(find.text(item.displayName));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(const Key('media-delete-selected')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(AlertDialog), matching: find.text('删除')),
    );
    await tester.pumpAndSettle();

    final progress = tester.widget<LinearProgressIndicator>(
      find.byKey(const Key('media-operation-progress')),
    );
    expect(progress.value, 0);
    expect(find.byType(AlertDialog), findsNothing);

    service.deleteGate!.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('media-operation-progress')), findsNothing);
    expect(service.deleted, [_photo, _video]);
  });

  testWidgets('batch copy shows byte progress in the top bar', (tester) async {
    service.copyGate = Completer<void>();
    await openGallery(tester);
    await tester.tap(find.byKey(const Key('media-select-mode')));
    await tester.pumpAndSettle();
    for (final item in [_photo, _video]) {
      await tester.tap(find.text(item.displayName));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byKey(const Key('media-copy-selected')));
    await tester.pump();

    final progress = tester.widget<LinearProgressIndicator>(
      find.byKey(const Key('media-operation-progress')),
    );
    expect(progress.value, isNotNull);
    expect(progress.value, greaterThan(0));
    expect(progress.value, lessThan(1));
    expect(find.byType(AlertDialog), findsNothing);

    service.copyGate!.complete();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('media-operation-progress')), findsNothing);
    expect(service.copied, [_photo, _video]);
  });
}
