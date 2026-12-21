import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mjolnir/pages/mobile_home.dart';
import 'package:mjolnir/services/adb_media_service.dart';
import 'package:mjolnir/services/mobile_link_client.dart';
import 'package:mjolnir/services/mobile_link_protocol.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Platform extends MobilePlatform {
  final notices = <String>[];
  int permissionRequests = 0;
  String access = 'full';
  int libraryCalls = 0;
  @override
  Future<void> toast(String message) async {
    notices.add(message);
  }

  @override
  Future<String> requestMediaPermission() async {
    permissionRequests++;
    return access;
  }

  @override
  Future<List<AdbMediaItem>> listMedia() async {
    libraryCalls++;
    return [
      for (var i = 0; i < 15; i++)
        AdbMediaItem(
          id: '$i',
          displayName: 'photo_$i.png',
          mimeType: 'image/png',
          type: AdbMediaType.image,
          sizeBytes: 2,
          dateAddedSeconds: 0,
        ),
      const AdbMediaItem(
        id: '0',
        displayName: 'video_0.mp4',
        mimeType: 'video/mp4',
        type: AdbMediaType.video,
        sizeBytes: 3,
        dateAddedSeconds: 0,
      ),
    ];
  }

  @override
  Future<Uint8List?> thumbnail(AdbMediaItem item) async => null;
}

class _Link extends MobileLinkClient {
  _Link(super.platform);
  MobileConnectionInfo? info;
  List<AdbMediaItem> sent = [];
  String? id;
  Completer<MobileConnectionInfo?>? pendingStatus;
  int statusChecks = 0;
  @override
  Future<MobileConnectionInfo?> status() async {
    statusChecks++;
    final pending = pendingStatus;
    pendingStatus = null;
    return pending == null ? info : pending.future;
  }

  @override
  Future<void> disconnect() async {
    info = null;
  }

  @override
  Future<MobileTransferProgress> transfer(
    String job,
    List<AdbMediaItem> items,
  ) async {
    sent = items;
    id = job;
    final progress = MobileTransferProgress(
      id: job,
      total: items.length,
      completed: 0,
      succeeded: 0,
      failed: 0,
      finished: false,
    );
    info = MobileConnectionInfo(
      computerName: 'test Mac',
      platform: 'macOS',
      usb: false,
      wireless: true,
      transfer: progress,
    );
    return progress;
  }
}

void main() {
  testWidgets('resume rechecks even with an older in-flight status request', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(420, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final platform = _Platform();
    final stale = Completer<MobileConnectionInfo?>();
    final link = _Link(platform)..pendingStatus = stale;
    await tester.pumpWidget(
      MaterialApp(
        home: MobileHome(platform: platform, link: link),
      ),
    );
    await tester.pump();
    expect(link.statusChecks, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    stale.complete(
      const MobileConnectionInfo(
        computerName: 'stale Mac',
        platform: 'macOS',
        usb: true,
        wireless: false,
      ),
    );
    await tester.pumpAndSettle();
    expect(link.statusChecks, 2);
    expect(find.text('未通过 Mjolnir 连接'), findsOneWidget);
    expect(find.text('stale Mac'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'gallery handles permission denial and retries with partial access',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(420, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final platform = _Platform()..access = 'denied';
      final link = _Link(platform)
        ..info = const MobileConnectionInfo(
          computerName: 'Mac',
          platform: 'macOS',
          usb: true,
          wireless: false,
        );
      await tester.pumpWidget(
        MaterialApp(
          home: MobileHome(platform: platform, link: link),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('mobile-open-gallery')));
      await tester.pumpAndSettle();
      expect(find.textContaining('需要允许读取手机图片和视频'), findsOneWidget);
      expect(platform.libraryCalls, 0);

      platform.access = 'partial';
      await tester.tap(find.text('重新申请权限/加载'));
      await tester.pumpAndSettle();
      expect(platform.libraryCalls, 1);
      expect(find.text('仅能访问部分照片，管理读取权限'), findsOneWidget);
      expect(find.byKey(const ValueKey('image_0_0_2')), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'root connection page, USB home, wireless gallery drag and background completion',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(420, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final platform = _Platform();
      final link = _Link(platform);
      await tester.pumpWidget(
        MaterialApp(
          home: MobileHome(platform: platform, link: link),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('连接电脑'), findsOneWidget);
      expect(find.text('未通过 Mjolnir 连接'), findsOneWidget);
      expect(find.text('打开开发者选项'), findsOneWidget);
      expect(find.text('传输图片/视频'), findsNothing);
      link.info = const MobileConnectionInfo(
        computerName: 'test Mac',
        platform: 'macOS',
        usb: true,
        wireless: false,
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('已连接电脑'), findsOneWidget);
      expect(find.text('test Mac'), findsOneWidget);
      expect(find.text('断开连接'), findsNothing);
      link.info = const MobileConnectionInfo(
        computerName: 'test Mac',
        platform: 'macOS',
        usb: false,
        wireless: true,
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('断开连接'), findsOneWidget);
      await tester.tap(find.byKey(const Key('mobile-open-gallery')));
      await tester.pumpAndSettle();
      expect(platform.permissionRequests, 1);
      final first = find.byKey(const ValueKey('image_0_0_2'));
      final third = find.byKey(const ValueKey('image_2_0_2'));
      expect(first, findsOneWidget);
      expect(third, findsOneWidget);
      final gesture = await tester.startGesture(tester.getCenter(first));
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveTo(tester.getCenter(third));
      await tester.pump(const Duration(milliseconds: 100));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(find.text('输出到电脑 (3)'), findsOneWidget);
      await tester.tap(find.byKey(const Key('mobile-send-media')));
      await tester.pumpAndSettle();
      expect(link.sent.map((e) => e.id), ['0', '1', '2']);
      expect(find.text('正在传输到电脑'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(find.text('查看传输进度'), findsOneWidget);
      final complete = MobileTransferProgress(
        id: link.id!,
        total: 3,
        completed: 3,
        succeeded: 3,
        failed: 0,
        finished: true,
      );
      link.info = MobileConnectionInfo(
        computerName: 'test Mac',
        platform: 'macOS',
        usb: false,
        wireless: true,
        transfer: complete,
      );
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(platform.notices, contains(complete.resultText));
      await tester.tap(find.byTooltip('返回主页'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('mobile-disconnect')));
      await tester.pumpAndSettle();
      expect(find.text('连接电脑'), findsOneWidget);
      expect(Navigator.of(tester.element(find.text('连接电脑'))).canPop(), isFalse);
      // Clean up periodic connection checks.
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('gallery tabs and swipes stay in sync with shared selection', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(420, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final platform = _Platform();
    final link = _Link(platform)
      ..info = const MobileConnectionInfo(
        computerName: 'Mac',
        platform: 'macOS',
        usb: true,
        wireless: false,
      );
    await tester.pumpWidget(
      MaterialApp(
        home: MobileHome(platform: platform, link: link),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('mobile-open-gallery')));
    await tester.pumpAndSettle();

    final tabs = find.byKey(const Key('mobile-media-tabs'));
    final pager = find.byKey(const Key('mobile-media-pager'));
    int currentTab() => DefaultTabController.of(tester.element(tabs)).index;
    Finder tile(String page, String item) => find.descendant(
      of: find.byKey(ValueKey('mobile-media-$page')),
      matching: find.byKey(ValueKey(item)),
    );
    bool selected(Finder item) => tester
        .widget<Semantics>(
          find.descendant(of: item, matching: find.byType(Semantics)).first,
        )
        .properties
        .selected!;
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.byType(TabBar), findsOneWidget);
    expect(find.byType(TabBarView), findsOneWidget);
    expect(currentTab(), 0);
    final allPhoto = tile('all', 'image_0_0_2');
    await tester.tap(allPhoto);
    await tester.pumpAndSettle();
    expect(find.text('输出到电脑 (1)'), findsOneWidget);

    await tester.tap(find.text('图片'));
    await tester.pumpAndSettle();
    expect(currentTab(), 1);
    final image = tile('images', 'image_0_0_2');
    expect(image.hitTestable(), findsOneWidget);
    expect(tile('images', 'video_0_0_3'), findsNothing);
    expect(selected(image), isTrue);
    await tester.tap(image);
    await tester.pumpAndSettle();
    expect(find.text('输出到电脑 (0)'), findsOneWidget);
    await tester.tap(image);
    await tester.pumpAndSettle();

    // A normal swipe changes tabs without changing selection.
    await tester.fling(pager, const Offset(-350, 0), 1000);
    await tester.pumpAndSettle();
    expect(currentTab(), 2);
    expect(find.text('输出到电脑 (1)'), findsOneWidget);
    final video = tile('videos', 'video_0_0_3');
    expect(video.hitTestable(), findsOneWidget);
    expect(tile('videos', 'image_0_0_2'), findsNothing);
    await tester.tap(video);
    await tester.pumpAndSettle();
    expect(find.text('输出到电脑 (2)'), findsOneWidget);

    await tester.fling(pager, const Offset(350, 0), 1000);
    await tester.pumpAndSettle();
    expect(currentTab(), 1);
    expect(selected(image), isTrue);
    await tester.tap(find.text('全部'));
    await tester.pumpAndSettle();
    expect(currentTab(), 0);
    expect(selected(allPhoto), isTrue);
    await tester.tap(find.byKey(const Key('mobile-send-media')));
    await tester.pumpAndSettle();
    expect(link.sent.map((item) => item.contentUri), [
      'content://media/external/images/media/0',
      'content://media/external/video/media/0',
    ]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'cold and warm launcher opens always check the root connection page',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final platform = _Platform();
      final link = _Link(platform)
        ..info = const MobileConnectionInfo(
          computerName: 'Mac',
          platform: 'macOS',
          usb: true,
          wireless: false,
        );
      await tester.pumpWidget(
        MaterialApp(
          home: MobileHome(platform: platform, link: link),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('已连接电脑'), findsOneWidget);
      await tester.tap(find.byKey(const Key('mobile-open-gallery')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('mobile-media-tabs')), findsOneWidget);
      void background() {
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      }

      void foreground() {
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.inactive,
        );
        tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        );
      }

      background();
      foreground();
      await tester.pumpAndSettle();
      expect(find.text('已连接电脑'), findsOneWidget);
      expect(find.byKey(const Key('mobile-media-tabs')), findsNothing);
      background();
      link.info = null;
      foreground();
      await tester.pumpAndSettle();
      expect(find.text('连接电脑'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
