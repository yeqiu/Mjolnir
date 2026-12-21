import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mjolnir/main.dart';
import 'package:mjolnir/services/device_info_parser.dart';
import 'package:mjolnir/services/paired_wireless.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/target_adb.dart';

const _guid = 'adb-mjolnir-integration-test';
const _fresh = '192.0.2.20:39123';

class _PairedAdb extends Adb {
  bool advertised = false;
  bool connected = false;
  final connects = <String>[];

  @override
  Future<List<MdnsService>> mdnsServices() async => [
    if (advertised)
      const MdnsService('$_guid (2)', '_adb-tls-connect._tcp.', _fresh),
  ];

  @override
  Future<String> run(List<String> args) async {
    if (args.first == 'devices') {
      return 'List of devices attached\n'
          '${connected ? '$_fresh device model:Test_Phone transport_id:1\n' : ''}';
    }
    if (args.first == 'connect') {
      if (args[1] != _fresh) {
        throw StateError('Expected the newly advertised port');
      }
      connects.add(args[1]);
      connected = true;
      return 'connected to $_fresh';
    }
    if (args.first == 'disconnect') {
      if (args[1] != _fresh) throw StateError('Unexpected disconnect target');
      connected = false;
      return 'disconnected $_fresh';
    }
    if (args[0] == '-s' && args[1] == _fresh && args[2] == 'shell') {
      return switch (args.sublist(3).join(' ')) {
        'getprop ro.build.version.release' => '15',
        'getprop ro.serialno' => 'integration-test-device',
        _ => '',
      };
    }
    fail('Unexpected ADB invocation: $args');
  }
}

// Only for an already configured TCP/IP port on the explicitly selected USB phone.
class _LegacyAdb extends TargetAdb {
  _LegacyAdb(this.endpoint) : super({endpoint});
  final String endpoint;
  bool _triedDirect = false;

  @override
  Future<String> run(List<String> args) async {
    if (args.length == 2 && args[0] == 'connect') {
      if (args[1] == endpoint) {
        _triedDirect = true;
      } else if (_triedDirect && args[1].startsWith('127.0.0.1:')) {
        // DesktopHome has bound its own loopback forward to this phone.
        serials.add(args[1]);
      }
    }
    if (args.length == 2 &&
        serials.contains(args[1]) &&
        (args[0] == 'connect' || args[0] == 'disconnect')) {
      final result = await Process.run(
        await path,
        args,
      ).timeout(const Duration(seconds: 15));
      if (result.exitCode != 0) {
        throw StateError('${result.stdout} ${result.stderr}');
      }
      return '${result.stdout}'.trim();
    }
    return super.run(args);
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'saved QR device appears passively and connects only on request to its new port',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        PairedWirelessReconnect.preferenceKey: [_guid],
      });
      final adb = _PairedAdb();
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: DesktopHome(
              onTheme: (_) {},
              theme: ThemeMode.system,
              adb: adb,
            ),
          ),
        );
        final connect = find.text('连接');
        await tester.pumpAndSettle();
        expect(find.text('当前连接的设备 (0)'), findsOneWidget);
        expect(find.text('历史设备 (1)'), findsOneWidget);
        expect(find.textContaining('当前不可连接'), findsOneWidget);
        await tester.tap(connect);
        await tester.pumpAndSettle();
        expect(find.textContaining('设备当前不可连接。'), findsOneWidget);
        expect(adb.connects, isEmpty);
        ScaffoldMessenger.of(tester.element(connect)).removeCurrentSnackBar();
        await tester.pumpAndSettle();

        adb.advertised = true;
        await tester.tap(find.byTooltip('刷新'));
        await tester.pumpAndSettle();
        expect(find.text(_fresh), findsOneWidget);
        expect(
          adb.connects,
          isEmpty,
          reason: 'Discovery is not a connect request',
        );

        await tester.tap(connect);
        // The live macOS test binding can settle before an async continuation
        // from a tap runs if it hasn't scheduled its first frame yet.
        for (var attempt = 0; adb.connects.isEmpty && attempt < 15; attempt++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        await tester.pumpAndSettle();
        expect(adb.connects, [_fresh]);
        expect(find.text('当前连接的设备 (1)'), findsOneWidget);
        expect(find.text('历史设备 (0)'), findsOneWidget);
        await tester.tap(find.text('断开'));
        await tester.pumpAndSettle();
        expect(find.text('当前连接的设备 (0)'), findsOneWidget);
        expect(find.text('历史设备 (1)'), findsOneWidget);
        expect(find.text('Test Phone'), findsOneWidget);
        expect(adb.connects, [_fresh]);
      } finally {
        await tester.pumpWidget(const SizedBox());
      }
    },
  );

  final usbSerial = Platform.environment['MJOLNIR_TEST_SERIAL'];
  final runLegacy = Platform.environment['MJOLNIR_TEST_LEGACY_WIRELESS'] == '1';
  testWidgets(
    'legacy history reconnect and disconnect on a selected physical device',
    (tester) async {
      final authorized = TargetAdb({usbSerial!});
      final hardware = await authorized.run([
        '-s',
        usbSerial,
        'shell',
        'getprop',
        'ro.serialno',
      ]);
      final port = await authorized.run([
        '-s',
        usbSerial,
        'shell',
        'getprop',
        'service.adb.tcp.port',
      ]);
      expect(
        int.tryParse(port),
        inInclusiveRange(1, 65535),
        reason: 'Requires an already configured ADB TCP port; this test does not enable one.',
      );
      final wifi = await authorized.run([
        '-s',
        usbSerial,
        'shell',
        'ip',
        '-4',
        'addr',
        'show',
        'wlan0',
      ]);
      final host = parseWlanIp(wifi);
      expect(host, isNotNull);
      final endpoint = '$host:$port';
      final adb = _LegacyAdb(endpoint);
      expect(
        parseAdbDevices(await adb.run(['devices', '-l'])),
        isEmpty,
        reason: 'Do not remove a pre-existing wireless transport.',
      );
      SharedPreferences.setMockInitialValues({
        'wireless': [endpoint],
      });
      Future<void> waitFor(Finder finder) async {
        final deadline = DateTime.now().add(const Duration(seconds: 25));
        while (finder.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(
          finder,
          findsOneWidget,
          reason: tester
              .widgetList<Text>(
                find.descendant(
                  of: find.byType(SnackBar),
                  matching: find.byType(Text),
                ),
              )
              .map((text) => text.data)
              .join('\n'),
        );
      }

      try {
        await tester.pumpWidget(
          MaterialApp(
            home: DesktopHome(
              onTheme: (_) {},
              theme: ThemeMode.system,
              adb: adb,
            ),
          ),
        );
        final history = find.text('历史设备 (1)');
        await waitFor(history);
        expect(parseAdbDevices(await adb.run(['devices', '-l'])), isEmpty);
        await tester.tap(find.text('连接'));
        await waitFor(find.text('断开'));
        final connected = parseAdbDevices(await adb.run(['devices', '-l']))
            .single;
        expect(
          await adb.run([
            '-s',
            connected.serial,
            'shell',
            'getprop',
            'ro.serialno',
          ]),
          hardware,
        );
        await tester.tap(find.text('断开'));
        await waitFor(history);
        expect(parseAdbDevices(await adb.run(['devices', '-l'])), isEmpty);
        expect(
          parseAdbDevices(await authorized.run(['devices', '-l'])).single.state,
          'device',
        );
        final prefs = await SharedPreferences.getInstance();
        expect(prefs.getStringList('wireless'), [endpoint]);
      } finally {
        await tester.pumpWidget(const SizedBox());
        for (final transport in parseAdbDevices(
          await adb.run(['devices', '-l']),
        )) {
          await adb.run(['disconnect', transport.serial]);
        }
      }
    },
    skip: !Platform.isMacOS || usbSerial == null || !runLegacy,
  );
}
