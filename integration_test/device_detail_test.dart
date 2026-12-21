import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mjolnir/main.dart';
import 'package:mjolnir/pages/device_detail_page.dart';
import 'package:mjolnir/services/mjolnir_workspace.dart';
import 'package:mjolnir/widgets/current_activity_dialog.dart';

import 'support/target_adb.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final serial = Platform.environment['MJOLNIR_TEST_SERIAL'];

  testWidgets(
    'device card opens detail page with quick actions and file manager',
    (tester) async {
      final adb = TargetAdb({
        serial!,
        ?Platform.environment['MJOLNIR_TEST_WIRELESS_SERIAL'],
      });
      final adbPath = await adb.path;
      final modelOutput = await Process.run(adbPath, [
        '-s',
        serial,
        'shell',
        'getprop',
        'ro.product.model',
      ]);
      final rawModel = '${modelOutput.stdout}'.trim();
      final displayModel = rawModel.replaceAll('_', ' ');
      final modelToken = 'model:${rawModel.replaceAll(' ', '_')}';
      final versionOutput = await Process.run(adbPath, [
        '-s',
        serial,
        'shell',
        'getprop',
        'ro.build.version.release',
      ]);
      final androidVersion = '${versionOutput.stdout}'.trim();
      final downloads = await Directory.systemTemp.createTemp(
        'mjolnir-detail-workspace-',
      );
      addTearDown(() => downloads.delete(recursive: true));
      final workspace = await MjolnirWorkspace.create(downloads);
      Future<Set<String>> filesIn(
        Directory directory, {
        bool recursive = false,
      }) async {
        final files = <String>{};
        if (!await directory.exists()) return files;
        await for (final entity in directory.list(
          recursive: recursive,
          followLinks: false,
        )) {
          if (entity is File) files.add(entity.path);
        }
        return files;
      }

      final mediaToken = '${DateTime.now().microsecondsSinceEpoch}';
      final testImageName = 'mjolnir_test_image_$mediaToken.png';
      final testVideoName = 'mjolnir_test_video_$mediaToken.mp4';
      final testImageRemote =
          '/sdcard/Android/media/com.mjolnir.test/$testImageName';
      final testVideoRemote =
          '/sdcard/Android/media/com.mjolnir.test/$testVideoName';
      final testTextNameA = 'mjolnir_file_test_${mediaToken}_a.txt';
      final testTextNameB = 'mjolnir_file_test_${mediaToken}_b.txt';
      final testTextRemoteA = '/sdcard/Download/$testTextNameA';
      final testTextRemoteB = '/sdcard/Download/$testTextNameB';
      final testImageFixture = File('test/fixtures/sample_image.png');
      final testVideoFixture = File('test/fixtures/sample_video.mp4');
      expect(await testImageFixture.exists(), isTrue);
      expect(await testVideoFixture.exists(), isTrue);
      final localTextDirectory = await Directory.systemTemp.createTemp(
        'mjolnir-integration-files-',
      );
      final localTextA = File('${localTextDirectory.path}/$testTextNameA')
        ..writeAsStringSync('file a');
      final localTextB = File('${localTextDirectory.path}/$testTextNameB')
        ..writeAsStringSync('file b');

      final screenshotsBefore = await filesIn(workspace.screenshots);
      final recordingsBefore = await filesIn(workspace.recordings);
      final exportedBefore = await filesIn(workspace.fromAndroid);

      Future<void> deleteExactDeviceMedia({
        required String typeUri,
        required String displayName,
        required String fallbackPath,
      }) async {
        final query = await Process.run(adbPath, [
          '-s',
          serial,
          'shell',
          'content query --uri $typeUri --projection _id:_display_name',
        ]);
        const marker = ', _display_name=';
        for (final rawLine in '${query.stdout}'.split('\n')) {
          final line = rawLine.endsWith('\r')
              ? rawLine.substring(0, rawLine.length - 1)
              : rawLine;
          if (!line.startsWith('Row:')) continue;
          final markerIndex = line.indexOf(marker);
          if (markerIndex < 0) continue;
          if (line.substring(markerIndex + marker.length) != displayName) {
            continue;
          }
          final id = RegExp(r'_id=(\d+)')
              .firstMatch(line.substring(0, markerIndex))
              ?.group(1);
          if (id == null) continue;
          await Process.run(adbPath, [
            '-s',
            serial,
            'shell',
            'content delete --uri $typeUri/$id',
          ]);
        }
        await Process.run(adbPath, [
          '-s',
          serial,
          'shell',
          'test -e $fallbackPath && rm $fallbackPath',
        ]);
      }

      addTearDown(() async {
        Future<void> removeNewFiles(
          Directory directory,
          Set<String> before,
        ) async {
          if (!await directory.exists()) return;
          await for (final entity in directory.list()) {
            if (entity is File && !before.contains(entity.path)) {
              await entity.delete();
            }
          }
        }

        await removeNewFiles(workspace.screenshots, screenshotsBefore);
        await removeNewFiles(workspace.recordings, recordingsBefore);
        await removeNewFiles(workspace.fromAndroid, exportedBefore);
        await deleteExactDeviceMedia(
          typeUri: 'content://media/external/images/media',
          displayName: testImageName,
          fallbackPath: testImageRemote,
        );
        await deleteExactDeviceMedia(
          typeUri: 'content://media/external/video/media',
          displayName: testVideoName,
          fallbackPath: testVideoRemote,
        );
        await Process.run(adbPath, [
          '-s',
          serial,
          'shell',
          'test -e $testTextRemoteA && rm $testTextRemoteA',
        ]);
        await Process.run(adbPath, [
          '-s',
          serial,
          'shell',
          'test -e $testTextRemoteB && rm $testTextRemoteB',
        ]);
        if (await localTextDirectory.exists()) {
          await localTextDirectory.delete(recursive: true);
        }
      });

      await Process.run(adbPath, [
        '-s',
        serial,
        'shell',
        'mkdir -p /sdcard/Android/media/com.mjolnir.test',
      ]);
      await Process.run(adbPath, [
        '-s',
        serial,
        'push',
        testImageFixture.path,
        testImageRemote,
      ]);
      await Process.run(adbPath, [
        '-s',
        serial,
        'push',
        testVideoFixture.path,
        testVideoRemote,
      ]);
      await Process.run(adbPath, [
        '-s',
        serial,
        'push',
        localTextA.path,
        testTextRemoteA,
      ]);
      await Process.run(adbPath, [
        '-s',
        serial,
        'push',
        localTextB.path,
        testTextRemoteB,
      ]);
      await Process.run(adbPath, [
        '-s',
        serial,
        'shell',
        'am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE '
            '-d file://$testImageRemote',
      ]);
      await Process.run(adbPath, [
        '-s',
        serial,
        'shell',
        'am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE '
            '-d file://$testVideoRemote',
      ]);

      await Process.run(adbPath, [
        '-s',
        serial,
        'shell',
        'input',
        'keyevent',
        'KEYCODE_WAKEUP',
      ]);
      await Process.run(adbPath, [
        '-s',
        serial,
        'shell',
        'wm',
        'dismiss-keyguard',
      ]);

      Future<void> waitFor(Finder finder, {int tries = 80}) async {
        for (var i = 0; i < tries; i++) {
          await tester.pump(const Duration(milliseconds: 250));
          if (finder.evaluate().isNotEmpty) return;
        }
      }

      Future<void> waitForGone(Finder finder, {int tries = 80}) async {
        for (var i = 0; i < tries; i++) {
          await tester.pump(const Duration(milliseconds: 250));
          if (finder.evaluate().isEmpty) return;
        }
      }

      Future<void> closeDialog() async {
        final close = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('关闭'),
        );
        await tester.tap(close.last);
        await tester.pump(const Duration(milliseconds: 200));
      }

      Future<void> clearNotice() async {
        expect(find.byType(SnackBar), findsOneWidget);
        expect(find.byType(AlertDialog), findsNothing);
        ScaffoldMessenger.of(tester.element(find.byType(SnackBar)))
            .removeCurrentSnackBar();
        await tester.pump(const Duration(milliseconds: 200));
      }

      await tester.pumpWidget(
        MaterialApp(
          home: DesktopHome(
            onTheme: (_) {},
            theme: ThemeMode.system,
            adb: adb,
            workspace: workspace,
          ),
        ),
      );
      final deviceTitleFinder = find.textContaining(displayModel);
      await waitFor(deviceTitleFinder);
      await waitFor(find.textContaining('Android $androidVersion'));
      expect(deviceTitleFinder, findsWidgets);
      expect(find.text('挂载到 Finder'), findsNothing);
      expect(find.byTooltip('传输记录'), findsNothing);

      final rawDevices = await adb.run(['devices', '-l']);
      final rawLines = rawDevices
          .split('\n')
          .where((line) => line.contains(modelToken));
      final hasUsbAndWirelessDuplicate =
          rawLines.any((line) => !line.startsWith('127.0.0.1:')) &&
          rawLines.any((line) => line.startsWith('127.0.0.1:'));
      if (Platform.environment['MJOLNIR_TEST_EXPECT_DUPLICATE'] == '1') {
        expect(hasUsbAndWirelessDuplicate, isTrue);
      }

      final card = find
          .ancestor(of: deviceTitleFinder.first, matching: find.byType(Card))
          .first;
      if (hasUsbAndWirelessDuplicate) {
        await waitFor(find.descendant(of: card, matching: find.text('无线已连接')));
        expect(
          find.descendant(of: card, matching: find.text('切换无线')),
          findsNothing,
        );
        expect(
          find.descendant(of: card, matching: find.text('断开无线')),
          findsOneWidget,
        );
        final disabledButton = find.descendant(
          of: card,
          matching: find.widgetWithText(OutlinedButton, '无线已连接'),
        );
        expect(tester.widget<OutlinedButton>(disabledButton).onPressed, isNull);
      }

      await tester.tap(deviceTitleFinder.first);
      await waitFor(find.text('快捷功能'));
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('文件管理'), findsOneWidget);
      expect(find.text('无线已连接'), findsNothing);
      final detail = tester.widget<DeviceDetailPage>(
        find.byType(DeviceDetailPage),
      );
      expect(
        find.byTooltip('切换无线'),
        detail.device.wirelessConnected ||
                isAdbWirelessSerial(detail.device.serial)
            ? findsNothing
            : findsOneWidget,
      );
      expect(find.text('保存截图'), findsOneWidget);
      expect(find.text('开始录屏'), findsOneWidget);
      expect(find.text('清除数据并重启'), findsOneWidget);
      expect(find.text('当前 Activity'), findsOneWidget);
      expect(find.text('卸载应用'), findsOneWidget);
      expect(find.text('导出 APK'), findsOneWidget);
      expect(find.text('系统信息'), findsNothing);
      expect(find.text('数据传输目录'), findsNothing);
      expect(
        find.byKey(const Key('quick-actions-drop-target')),
        findsOneWidget,
      );
      expect(find.text('将 APK 拖到此页面安装到手机'), findsOneWidget);
      expect(find.text('将 APK 或 Mjolnir 分包 ZIP 拖到此页面安装到手机'), findsNothing);
      final quickActionTitles = [
        '保存截图',
        '开始录屏',
        '清除数据并重启',
        '当前 Activity',
        '卸载应用',
        '导出 APK',
      ];
      final quickActionOffsets = quickActionTitles
          .map(
            (title) => tester.getTopLeft(
              find.ancestor(of: find.text(title), matching: find.byType(Card)),
            ),
          )
          .toList();
      bool appearsBefore(Offset first, Offset second) {
        if ((first.dy - second.dy).abs() <= 8) {
          return second.dx > first.dx;
        }
        return second.dy > first.dy;
      }

      for (var index = 0; index < quickActionOffsets.length - 1; index++) {
        expect(
          appearsBefore(
            quickActionOffsets[index],
            quickActionOffsets[index + 1],
          ),
          isTrue,
          reason:
              '${quickActionTitles[index]} 应排在 '
              '${quickActionTitles[index + 1]} 之前',
        );
      }
      final systemText = tester.widget<Text>(
        find.descendant(
          of: find.byKey(const Key('device-system-line')),
          matching: find.byType(Text),
        ),
      );
      final storageText = tester.widget<Text>(
        find.descendant(
          of: find.byKey(const Key('device-storage-line')),
          matching: find.byType(Text),
        ),
      );
      final batteryText = tester.widget<Text>(
        find.descendant(
          of: find.byKey(const Key('device-battery-line')),
          matching: find.byType(Text),
        ),
      );
      expect(systemText.data, 'Android $androidVersion');
      expect(storageText.data, startsWith('存储 '));
      expect(batteryText.data, startsWith('电量 '));
      for (final line in [systemText, storageText, batteryText]) {
        expect(line.maxLines, 1);
        expect(line.softWrap, isFalse);
      }

      await tester.ensureVisible(find.text('保存截图'));
      await tester.tap(find.text('保存截图'));
      await waitFor(find.textContaining('截图已保存'), tries: 100);
      expect(find.textContaining('截图已保存'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(
        (await filesIn(workspace.screenshots))
            .any((path) => !screenshotsBefore.contains(path)),
        isTrue,
      );
      await clearNotice();
      expect(find.textContaining('截图已保存'), findsNothing);
      expect(find.textContaining(workspace.screenshots.path), findsNothing);

      await tester.ensureVisible(find.text('开始录屏'));
      await tester.tap(find.text('开始录屏'));
      await waitFor(find.text('结束录屏'));
      expect(find.text('结束录屏'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.ensureVisible(find.text('结束录屏'));
      await tester.tap(find.text('结束录屏'));
      await waitFor(find.textContaining('录屏已保存'), tries: 120);
      expect(find.textContaining('录屏已保存'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(
        (await filesIn(workspace.recordings))
            .any((path) => !recordingsBefore.contains(path)),
        isTrue,
      );
      await clearNotice();
      expect(find.textContaining('录屏已保存'), findsNothing);
      expect(find.textContaining(workspace.recordings.path), findsNothing);

      expect(find.byTooltip('查看系统信息'), findsOneWidget);
      await tester.tap(find.byKey(const Key('device-avatar')));
      await waitFor(find.text('Android 系统信息'));
      expect(find.textContaining('厂商：'), findsOneWidget);
      expect(find.textContaining('Android 版本：'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      await closeDialog();

      await tester.ensureVisible(find.text('当前 Activity'));
      await tester.tap(find.text('当前 Activity'));
      final dialog = find.byType(CurrentActivityDialog);
      await waitFor(dialog);
      final info = tester.widget<CurrentActivityDialog>(dialog).info;
      expect(find.textContaining('应用包名：'), findsNothing);
      expect(find.byTooltip('复制包名'), findsOneWidget);
      expect(find.byTooltip('复制Activity'), findsOneWidget);
      expect(find.text(info.packageName), findsOneWidget);
      expect(find.text(info.activityName), findsOneWidget);
      if (info.appName != null) expect(find.byTooltip('复制应用名'), findsOneWidget);
      await closeDialog();

      await tester.ensureVisible(find.text('清除数据并重启'));
      await tester.tap(find.text('清除数据并重启'));
      await waitFor(find.text('清除当前应用数据并重启'));
      expect(find.textContaining('该操作不可恢复'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pump(const Duration(milliseconds: 200));

      await tester.ensureVisible(find.text('卸载应用'));
      await tester.tap(find.text('卸载应用'));
      await waitFor(find.text('卸载当前应用'));
      expect(find.textContaining('该操作不可恢复'), findsOneWidget);
      expect(find.text('卸载'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pump(const Duration(milliseconds: 200));

      await Process.run(adbPath, [
        '-s',
        serial,
        'shell',
        'am',
        'start',
        '-a',
        'android.settings.SETTINGS',
      ]);
      await tester.pump(const Duration(milliseconds: 800));
      final settingsPaths = await Process.run(adbPath, [
        '-s',
        serial,
        'shell',
        'pm',
        'path',
        'com.android.settings',
      ]);
      final settingsIsSplit =
          '${settingsPaths.stdout}'
              .split('\n')
              .where((line) => line.trim().startsWith('package:'))
              .length >
          1;
      await tester.ensureVisible(find.text('导出 APK'));
      await tester.tap(find.text('导出 APK'));
      await waitFor(
        find.textContaining(settingsIsSplit ? '分包 APK ZIP 已导出' : 'APK 已导出'),
        tries: 160,
      );
      expect(
        find.textContaining(settingsIsSplit ? '分包 APK ZIP 已导出' : 'APK 已导出'),
        findsOneWidget,
      );
      expect(find.byType(LinearProgressIndicator), findsNothing);
      final exportedFiles = (await filesIn(workspace.fromAndroid))
          .where((path) => !exportedBefore.contains(path))
          .where((path) => path.endsWith(settingsIsSplit ? '.zip' : '.apk'))
          .toList();
      expect(exportedFiles, hasLength(1));
      expect(await File(exportedFiles.single).length(), greaterThan(1000));
      await clearNotice();

      await tester.tap(find.text('文件管理'));
      await waitFor(find.text('Download'));
      expect(find.text('上传'), findsOneWidget);
      expect(find.text('新建文件夹'), findsOneWidget);
      expect(find.text('sdcard'), findsOneWidget);
      expect(find.byType(PopupMenuButton<String>), findsNothing);

      await tester.tap(
        find.text('Download').first,
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await waitFor(find.text('复制到本机'));
      expect(find.text('复制到本机'), findsOneWidget);
      expect(find.text('重命名'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
      await tester.pump(const Duration(milliseconds: 200));

      await tester.tap(find.text('Download').first);
      await waitFor(find.text('sdcard/Download'));
      expect(find.text('sdcard/Download'), findsOneWidget);
      expect(find.byTooltip('主页'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text(testTextNameA),
        180,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.byKey(const Key('file-select-mode')));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.ensureVisible(find.text(testTextNameA));
      await tester.tap(find.text(testTextNameA));
      await tester.ensureVisible(find.text(testTextNameB));
      await tester.tap(find.text(testTextNameB));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('已选择 2 项'), findsOneWidget);
      await tester.tap(find.byKey(const Key('file-copy-selected')));
      await waitFor(find.textContaining('已复制 2 项到本机'), tries: 120);
      expect(find.textContaining('已复制 2 项到本机'), findsOneWidget);
      final copiedTextFiles = await filesIn(workspace.fromAndroid);
      expect(
        copiedTextFiles.where((path) => path.endsWith(testTextNameA)),
        hasLength(1),
      );
      expect(
        copiedTextFiles.where((path) => path.endsWith(testTextNameB)),
        hasLength(1),
      );
      await clearNotice();

      await tester.tap(find.byKey(const Key('file-select-mode')));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.ensureVisible(find.text(testTextNameA));
      await tester.tap(find.text(testTextNameA));
      await tester.ensureVisible(find.text(testTextNameB));
      await tester.tap(find.text(testTextNameB));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('已选择 2 项'), findsOneWidget);
      await tester.tap(find.byKey(const Key('file-delete-selected')));
      await waitFor(find.text('删除所选文件'));
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('删除'),
        ),
      );
      await waitForGone(find.text(testTextNameA), tries: 80);
      expect(find.text(testTextNameA), findsNothing);
      expect(find.text(testTextNameB), findsNothing);
      await tester.pump(const Duration(milliseconds: 500));

      await tester.tap(find.byTooltip('主页'));
      await waitFor(find.text('sdcard'));
      expect(find.text('sdcard'), findsOneWidget);

      await tester.tap(find.text('相册'));
      await waitFor(find.text('手机相册'));
      expect(find.byKey(const Key('media-filter-all')), findsOneWidget);
      expect(find.byKey(const Key('media-filter-images')), findsOneWidget);
      expect(find.byKey(const Key('media-filter-videos')), findsOneWidget);

      expect(find.byType(TextField), findsNothing);
      await waitFor(find.text(testImageName), tries: 100);
      await waitFor(find.text(testVideoName), tries: 100);
      expect(find.text(testImageName), findsOneWidget);
      expect(find.text(testVideoName), findsOneWidget);

      await tester.tap(find.byKey(const Key('media-filter-images')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(testImageName), findsOneWidget);
      expect(find.text(testVideoName), findsNothing);

      await tester.tap(find.byKey(const Key('media-filter-videos')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(testImageName), findsNothing);
      expect(find.text(testVideoName), findsOneWidget);

      await tester.tap(find.byKey(const Key('media-filter-all')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text(testImageName), findsOneWidget);
      expect(find.text(testVideoName), findsOneWidget);

      final beforeCardTap = await filesIn(workspace.fromAndroid);
      // Right click opens the per-item menu for both media types.
      for (final name in [testImageName, testVideoName]) {
        await tester.tap(
          find.text(name),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await waitFor(find.text('删除'));
        expect(find.text('复制到本机'), findsOneWidget);
        await tester.tap(find.text('复制到本机'));
        await waitFor(find.textContaining('复制完成'), tries: 160);
        await clearNotice();
      }
      expect(
        (await filesIn(workspace.fromAndroid)).length,
        beforeCardTap.length + 2,
      );

      final beforeBatchCopy = await filesIn(workspace.fromAndroid);
      await tester.tap(find.byKey(const Key('media-select-mode')));
      await tester.pump(const Duration(milliseconds: 200));
      await tester.tap(find.text(testImageName));
      await tester.tap(find.text(testVideoName));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('已选择 2 项'), findsOneWidget);
      expect(find.text('全选当前'), findsNothing);
      await tester.tap(find.byKey(const Key('media-copy-selected')));
      await waitFor(find.textContaining('复制完成'), tries: 160);
      final afterBatchCopy = await filesIn(workspace.fromAndroid);
      expect(afterBatchCopy.length, beforeBatchCopy.length + 2);
      await clearNotice();

      for (final name in [testImageName, testVideoName]) {
        await tester.tap(
          find.text(name),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await waitFor(find.text('删除'));
        await tester.tap(find.text('删除'));
        await waitFor(find.text(name == testImageName ? '删除图片' : '删除视频'));
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('删除'),
          ),
        );
        await waitForGone(find.text(name), tries: 80);
      }

      await tester.tap(find.byTooltip('返回设备列表'));
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Mjolnir'), findsWidgets);
      await tester.pumpWidget(const SizedBox());
    },
    timeout: const Timeout(Duration(minutes: 5)),
    skip: serial == null,
  );
}
