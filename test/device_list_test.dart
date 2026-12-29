import 'dart:io';

import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/gestures.dart'
    show kSecondaryMouseButton, PointerDeviceKind;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mjolnir/main.dart';
import 'package:mjolnir/pages/device_detail_page.dart';
import 'package:mjolnir/services/mjolnir_workspace.dart';
import 'package:mjolnir/services/device_info_parser.dart';
import 'package:mjolnir/services/device_icon_store.dart';
import 'package:mjolnir/widgets/android_version_avatar.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _base = 'adb-test-phone._adb-tls-connect._tcp';
const _alias = 'adb-test-phone (2)._adb-tls-connect._tcp';

class _DeviceAdb extends Adb {
  _DeviceAdb({required this.staleBase});
  final bool staleBase;
  final statsRequests = <String>[];

  @override
  Future<String> run(List<String> args) async {
    if (args.first == 'devices') {
      return 'List of devices attached\n'
          '$_alias device product:cupid model:2201123C transport_id:2\n'
          '$_base device product:cupid model:2201123C transport_id:1\n';
    }
    if (args.first != '-s' || args[2] != 'shell') {
      fail('Unexpected ADB command: $args');
    }
    final serial = args[1];
    statsRequests.add(serial);
    if (staleBase && serial == _base) throw StateError('base vanished');
    return switch (args.sublist(3).join(' ')) {
      'getprop ro.build.version.release' => '15',
      'dumpsys battery' => 'level: 64',
      'df -k /storage/emulated/0' =>
        'fuse 2097152 1048576 1048576 50% /storage',
      'settings get global device_name' => 'Xiaomi 12',
      'getprop ro.serialno' => 'test-serial',
      _ => '',
    };
  }
}

class _RemarkAdb extends Adb {
  static const usb = 'test-serial';
  static const wifi = 'adb-test-phone._adb-tls-connect._tcp';
  List<String> transports = [usb];

  @override
  Future<String> get path async => 'unused';

  @override
  Future<List<MdnsService>> mdnsServices() async => const [];

  @override
  Future<String> run(List<String> args) async {
    if (args.first == 'devices') {
      return [
        'List of devices attached',
        for (final serial in transports)
          '$serial device product:cupid model:2201123C transport_id:1',
      ].join('\n');
    }
    expect(args.first, '-s');
    expect(args[2], 'shell');
    return switch (args.sublist(3).join(' ')) {
      'getprop ro.build.version.release' => '15',
      'dumpsys battery' => 'level: 64',
      'df -k /storage/emulated/0' =>
        'fuse 2097152 1048576 1048576 50% /storage',
      'settings get global device_name' => 'Xiaomi 12',
      'getprop ro.serialno' => usb,
      'ip -4 addr show' =>
        '2: wlan0: <UP>\n    inet 192.168.1.22/24 scope global wlan0',
      _ => '',
    };
  }
}

class _HistoryAdb extends _DeviceAdb {
  _HistoryAdb() : super(staleBase: false);
  int connects = 0;

  @override
  Future<List<MdnsService>> mdnsServices() async => const [
    MdnsService('saved-phone', '_adb-tls-connect._tcp', '192.168.1.22:37123'),
  ];

  @override
  Future<String> run(List<String> args) async {
    if (args.first == 'connect') {
      connects++;
      return 'connected to ${args[1]}';
    }
    return super.run(args);
  }
}

class _DisconnectAdb extends _RemarkAdb {
  static const oldEndpoint = '192.168.1.22:5555';
  static const newEndpoint = '192.168.1.22:39201';
  static const guid = 'adb-test-phone';
  final actions = <List<String>>[];

  @override
  Future<List<MdnsService>> mdnsServices() async => const [
    MdnsService(guid, '_adb-tls-connect._tcp', newEndpoint),
  ];

  @override
  Future<String> run(List<String> args) async {
    if (args.first == 'disconnect') {
      actions.add(args);
      transports = transports.where((serial) => serial != args[1]).toList();
      return 'disconnected ${args[1]}';
    }
    if (args.first == 'connect') {
      actions.add(args);
      expect(args[1], newEndpoint);
      transports = [args[1]];
      return 'connected to ${args[1]}';
    }
    return super.run(args);
  }
}

void main() {
  for (final staleBase in [false, true]) {
    testWidgets(
      'one full card for two ADB aliases (preferred stale: $staleBase)',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final adb = _DeviceAdb(staleBase: staleBase);
        await tester.pumpWidget(
          MaterialApp(
            home: DesktopHome(
              onTheme: (_) {},
              theme: ThemeMode.system,
              adb: adb,
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(Card), findsOneWidget);
        expect(find.text('Xiaomi 12 · 2201123C'), findsOneWidget);
        expect(find.text('Android 15 · 存储 1.0 / 2.0 GiB'), findsOneWidget);
        expect(find.text('电量 64%'), findsOneWidget);
        expect(
          find.text('${staleBase ? _alias : _base} · 无线连接'),
          findsOneWidget,
        );
        expect(adb.statsRequests, [
          ...List.filled(6, _base),
          if (staleBase) ...List.filled(6, _alias),
        ]);
        final queries = adb.statsRequests.length;
        await tester.pump(const Duration(seconds: 5));
        await tester.pump();
        expect(adb.statsRequests.length, queries);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('paired wireless history is passive and separate', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'pairedWirelessGuids': ['saved-phone'],
    });
    final adb = _HistoryAdb();
    await tester.pumpWidget(
      MaterialApp(
        home: DesktopHome(onTheme: (_) {}, theme: ThemeMode.system, adb: adb),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('当前连接的设备 (1)'), findsOneWidget);
    expect(find.text('历史设备 (1)'), findsOneWidget);
    expect(find.text('192.168.1.22:37123'), findsOneWidget);
    expect(adb.connects, 0, reason: 'history discovery must not auto-connect');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'history uses the connected title and merges routes across restarts',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        'pairedWirelessGuids': [
          'adb-test-serial-a4b5c6',
          'adb-test-serial-d7e8f9',
        ],
        'wireless': ['192.168.1.22:5555'],
        'deviceRemark.hardware:test-serial': '工作手机',
      });
      final iconDirectory = Directory.systemTemp.createTempSync(
        'mjolnir-history-icons-',
      );
      addTearDown(() => iconDirectory.deleteSync(recursive: true));
      final iconBytes = File('assets/android_versions/15.png')
          .readAsBytesSync();
      final icons = DeviceIconStore(directory: iconDirectory);
      await tester.runAsync(
        () => icons.save('hardware:test-serial', iconBytes),
      );
      final adb = _RemarkAdb();
      const title = '工作手机(Xiaomi 12 · 2201123C)';
      Future<void> open() async {
        final store = DeviceIconStore(directory: iconDirectory);
        await tester.runAsync(store.load);
        await tester.pumpWidget(
          MaterialApp(
            home: DesktopHome(
              onTheme: (_) {},
              theme: ThemeMode.system,
              adb: adb,
              deviceIcons: store,
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await open();
      expect(find.text('历史设备 (0)'), findsOneWidget);
      expect(find.text(title), findsOneWidget);
      expect(
        tester
            .widget<AndroidVersionAvatar>(find.byType(AndroidVersionAvatar))
            .customIcon,
        iconBytes,
      );
      adb.transports = [];
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('当前连接的设备 (0)'), findsOneWidget);
      expect(find.text('历史设备 (1)'), findsOneWidget);
      expect(
        tester
            .widget<AndroidVersionAvatar>(find.byType(AndroidVersionAvatar))
            .customIcon,
        iconBytes,
      );
      expect(find.text(title), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await open();
      expect(
        tester
            .widget<AndroidVersionAvatar>(find.byType(AndroidVersionAvatar))
            .customIcon,
        iconBytes,
      );
      expect(find.text('历史设备 (1)'), findsOneWidget);
      expect(find.text(title), findsOneWidget);
      await tester.tap(find.byTooltip('忘记设备'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text(title), findsOneWidget);
      await tester.tap(find.byTooltip('忘记设备'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('忘记设备'));
      await tester.pumpAndSettle();
      expect(find.text('历史设备 (0)'), findsOneWidget);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList('wireless'), isEmpty);
      expect(prefs.getStringList('pairedWirelessGuids'), isEmpty);
      expect(prefs.getString('deviceRemark.hardware:test-serial'), '工作手机');
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final paired in [true, false]) {
    testWidgets(
      'disconnect keeps history and USB; manual reconnect uses new port (paired: $paired)',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          if (paired) 'pairedWirelessGuids': [_DisconnectAdb.guid],
          'wireless': [_DisconnectAdb.oldEndpoint],
          'deviceRemark.hardware:test-serial': '工作手机',
        });
        final adb = _DisconnectAdb()
          ..transports = [
            _RemarkAdb.usb,
            _DisconnectAdb.oldEndpoint,
            if (paired) _RemarkAdb.wifi,
          ];
        Future<void> open() async {
          await tester.pumpWidget(
            MaterialApp(
              home: DesktopHome(
                onTheme: (_) {},
                theme: ThemeMode.system,
                adb: adb,
              ),
            ),
          );
          await tester.pumpAndSettle();
        }

        await open();
        await tester.tap(find.text('断开无线'));
        await tester.pumpAndSettle();
        expect(
          adb.actions.map((args) => args.join(' ')),
          unorderedEquals([
            'disconnect ${_DisconnectAdb.oldEndpoint}',
            if (paired) 'disconnect ${_RemarkAdb.wifi}',
          ]),
        );
        expect(adb.transports, [_RemarkAdb.usb]);
        expect(find.text('当前连接的设备 (1)'), findsOneWidget);
        expect(find.text('历史设备 (0)'), findsOneWidget);

        // Once USB is unplugged, the same named device appears once in history.
        adb.transports = [];
        await tester.pumpWidget(const SizedBox());
        await open();
        expect(find.text('当前连接的设备 (0)'), findsOneWidget);
        expect(find.text('历史设备 (1)'), findsOneWidget);
        expect(find.text('工作手机(Xiaomi 12 · 2201123C)'), findsOneWidget);
        expect(find.text(_DisconnectAdb.newEndpoint), findsOneWidget);
        expect(adb.actions.where((args) => args.first == 'connect'), isEmpty);
        await tester.tap(find.text('连接'));
        await tester.pumpAndSettle();
        expect(adb.actions.last, ['connect', _DisconnectAdb.newEndpoint]);
        expect(find.text('当前连接的设备 (1)'), findsOneWidget);
        expect(find.text('历史设备 (0)'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'device detail centers a wrapped title and stats under the avatar',
    (tester) async {
      final temp = Directory.systemTemp.createTempSync(
        'mjolnir-sidebar-widget-',
      );
      addTearDown(() => temp.deleteSync(recursive: true));
      final workspace = (await tester.runAsync(
        () => MjolnirWorkspace.create(temp),
      ))!;
      const name = 'Android SDK built for arm64';
      final device = Device('emulator', 'device', '', name)
        ..androidVersion = '17'
        ..battery = 100
        ..storageText = '存储 0.0 / 9.7 GiB';
      final avatar = find.byKey(const Key('device-avatar'));
      final title = find.byKey(const Key('device-original-name'));
      final edit = find.byTooltip('编辑备注名');
      final info = [
        find.byKey(const Key('device-remark-name')),
        for (final key in ['system', 'battery', 'storage'])
          find.descendant(
            of: find.byKey(Key('device-$key-line')),
            matching: find.byType(Text),
          ),
      ];

      for (final canEdit in [true, false]) {
        await tester.pumpWidget(
          MaterialApp(
            home: DeviceDetailPage(
              device: device,
              adbPath: 'unused',
              workspace: workspace,
              remark: '测试设备',
              onSaveRemark: canEdit ? (_) async {} : null,
            ),
          ),
        );
        await tester.pumpAndSettle();

        Finder sidebarEntry(String label) => find.descendant(
          of: find.byKey(const Key('device-detail-sidebar')),
          matching: find.text(label),
        );
        expect(
          tester.getTopLeft(sidebarEntry('应用管理')).dy,
          greaterThan(tester.getTopLeft(sidebarEntry('快捷功能')).dy),
        );
        final center = tester.getCenter(avatar).dx;
        final paragraph = tester.renderObject<RenderParagraph>(title);
        final lines = paragraph
            .getBoxesForSelection(
              TextSelection(baseOffset: 0, extentOffset: name.length),
            )
            .map((box) => box.top)
            .toSet();
        expect(lines.length, greaterThan(1));
        expect(tester.widget<Text>(title).textAlign, TextAlign.center);
        for (final text in [title, ...info]) {
          expect(tester.getCenter(text).dx, closeTo(center, 0.01));
        }
        expect(edit, findsNothing);
        if (canEdit) {
          await tester.tap(
            avatar,
            buttons: kSecondaryMouseButton,
            kind: PointerDeviceKind.mouse,
          );
          await tester.pumpAndSettle();
          expect(find.text('设置备注名'), findsOneWidget);
          expect(find.text('修改图标'), findsOneWidget);
          await tester.tapAt(const Offset(550, 50));
          await tester.pumpAndSettle();
        }
      }
    },
  );

  testWidgets(
    'edit device remark and retain it over USB and wireless connections',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final temp = Directory.systemTemp.createTempSync(
        'mjolnir-remark-widget-',
      );
      addTearDown(() => temp.deleteSync(recursive: true));
      final workspace = (await tester.runAsync(
        () => MjolnirWorkspace.create(temp),
      ))!;
      await tester.binding.setSurfaceSize(const Size(1200, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final adb = _RemarkAdb();
      const originalTitle = 'Xiaomi 12 · 2201123C';
      const noteTitle = '工作手机($originalTitle)';
      final note = find.byKey(const Key('device-remark-name'));
      final original = find.byKey(const Key('device-original-name'));
      final edit = find.byTooltip('编辑备注名');
      final input = find.byKey(const Key('device-remark-input'));
      final avatar = find.byKey(const Key('device-avatar'));

      Future<void> start() async {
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
        await tester.pumpAndSettle();
      }

      Future<void> open(String title) async {
        await tester.tap(find.text(title));
        await tester.pumpAndSettle();
        expect(original, findsOneWidget);
        expect(tester.widget<Text>(original).data, originalTitle);
        expect(edit, findsNothing);
        expect(find.byTooltip('投屏/控制'), findsOneWidget);
        expect(find.text('无线已连接'), findsNothing);
      }

      Future<void> back() async {
        await tester.tap(find.byTooltip('返回设备列表'));
        await tester.pumpAndSettle();
      }

      Future<void> openRemarkMenu() async {
        await tester.tap(
          avatar,
          buttons: kSecondaryMouseButton,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('设置备注名'));
        await tester.pumpAndSettle();
      }

      Future<void> enterRemark(String text, {bool save = true}) async {
        await openRemarkMenu();
        await tester.enterText(input, text);
        await tester.tap(find.text(save ? '保存' : '取消'));
        await tester.pumpAndSettle();
      }

      Future<void> refresh() async {
        await tester.tap(find.byTooltip('刷新'));
        await tester.pumpAndSettle();
      }

      await start();
      await open(originalTitle);
      expect(find.byTooltip('切换无线'), findsOneWidget);
      expect(note, findsNothing);
      await enterRemark('  工作手机  ');
      expect(tester.widget<Text>(note).data, '工作手机');
      expect(
        tester.getTopLeft(note).dy,
        greaterThan(tester.getBottomLeft(original).dy),
      );
      await enterRemark('取消修改', save: false);
      expect(tester.widget<Text>(note).data, '工作手机');
      // The wireless button disappears during the same detail-page session.
      adb.transports = [_RemarkAdb.usb, _RemarkAdb.wifi];
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('切换无线'), findsNothing);
      expect(find.text('无线已连接'), findsNothing);
      expect(find.byTooltip('投屏/控制'), findsOneWidget);
      expect(tester.widget<Text>(note).data, '工作手机');
      await back();
      expect(find.text(noteTitle), findsOneWidget);

      // A different transport for the same physical phone retains its remark.
      adb.transports = [_RemarkAdb.wifi];
      await refresh();
      await open(noteTitle);
      expect(tester.widget<Text>(note).data, '工作手机');
      expect(find.text('切换无线'), findsNothing);
      await enterRemark('无线备注');
      expect(tester.widget<Text>(note).data, '无线备注');
      await back();
      expect(find.text('无线备注($originalTitle)'), findsOneWidget);

      // An app restart and simultaneously connected USB + Wi-Fi share the note.
      await tester.pumpWidget(const SizedBox());
      adb.transports = [_RemarkAdb.usb, _RemarkAdb.wifi];
      await start();
      expect(find.byType(Card), findsOneWidget);
      await open('无线备注($originalTitle)');
      expect(find.text('切换无线'), findsNothing);
      expect(tester.widget<Text>(note).data, '无线备注');
      await openRemarkMenu();
      expect(tester.widget<TextFormField>(input).initialValue, '无线备注');
      await tester.enterText(input, '');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(note, findsNothing);
      await back();
      expect(find.text(originalTitle), findsOneWidget);
      expect(find.text('无线备注($originalTitle)'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
