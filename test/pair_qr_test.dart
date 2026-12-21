import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mjolnir/main.dart';
import 'package:mjolnir/services/device_info_parser.dart';
import 'package:qr_flutter/qr_flutter.dart';

class _PairingAdb extends Adb {
  _PairingAdb({required this.serviceName});

  final String serviceName;
  final calls = <List<String>>[];
  final pairingCodes = <String>[];
  bool paired = false;
  bool matchingAvailable = true;
  bool nativeOnly = false;

  @override
  Future<String> pair(String address, String code) =>
      run(['pair', address, code]);

  @override
  Future<String> run(List<String> args) async {
    calls.add(args);
    if (args.first == 'mdns') {
      if (nativeOnly) return 'List of discovered mdns services';
      if (paired) {
        return 'List of discovered mdns services\n'
            'adb-connect\t_adb-tls-connect._tcp\t10.0.0.2:5555';
      }
      final pairingName = matchingAvailable ? serviceName : 'OtherService';
      return 'List of discovered mdns services\n'
          '$pairingName\t_adb-tls-pairing._tcp\t10.0.0.2:37000';
    }
    if (args.first == 'pair') {
      pairingCodes.add(args[2]);
      if (args[2] != '123456') return 'Failed: Wrong password';
      paired = true;
      return 'Successfully paired to 10.0.0.2:37000';
    }
    return '';
  }
}

class _ConnectDiscoveryAdb extends Adb {
  _ConnectDiscoveryAdb(this.services);

  final List<MdnsService> services;

  @override
  Future<List<MdnsService>> mdnsServices() async => services;
}

Future<void> _openPairing(WidgetTester tester, PairQrDialog dialog) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => showPairQrDialog(context, dialog),
            child: const Text('打开配对'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开配对'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const channel = MethodChannel('mjolnir/macos');
  setUp(() => messenger.setMockMethodCallHandler(channel, (_) async => []));
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('ADB pairing payload uses the Studio service name and password', () {
    expect(
      adbPairingQrPayload('studio-0123456789', 'TestAB123456'),
      'WIFI:T:ADB;S:studio-0123456789;P:TestAB123456;;',
    );
  });

  test('generated QR fields use the observed Android Studio format', () {
    expect(
      generateAdbPairingServiceName(random: Random(42)),
      matches(r'^studio-[0-9a-f]{10}$'),
    );
    expect(
      generateAdbPairingPassword(random: Random(42)),
      matches(r'^[0-9A-Za-z]{12}$'),
    );
  });

  test(
    'a late port leaves QR pairing waiting for automatic connection',
    () async {
      final adb = _PairingAdb(serviceName: 'studio-0123456789');
      final message = await finishAdbPairing(
        adb,
        '10.0.0.2:37000',
        (_) => throw StateError('must not try the legacy 5555 port'),
        pairingOutput: 'Successfully paired to 127.0.0.1:62000 [guid=adb-test]',
        attempts: 1,
        continueInBackground: true,
      );
      expect(message, contains('会继续自动连接'));
      expect(message, isNot(contains('手动连接')));
      expect(
        isAdbPairSuccess('Failed: Successfully paired but could not add key'),
        isFalse,
      );
    },
  );

  test('pairing adopts ADB native connection before opening a relay', () async {
    final adb = _ConnectDiscoveryAdb(const [
      MdnsService('adb-test (2)', '_adb-tls-connect._tcp.', '10.0.0.2:40045'),
    ]);
    var checks = 0;
    final result = await finishAdbPairing(
      adb,
      '10.0.0.2:37000',
      (_) async => fail('native transport arrived during discovery'),
      pairingOutput: 'Successfully paired to 127.0.0.1:62000 [guid=adb-test]',
      attempts: 1,
      findExisting: (candidates) async {
        checks++;
        return candidates.contains('10.0.0.2:40045');
      },
    );
    expect(checks, 2);
    expect(result, '配对并连接成功');
  });

  test('pairing skips a stale connect port and uses the same GUID with a Bonjour suffix', () async {
    const type = '_adb-tls-connect._tcp.';
    const guid = 'adb-test-guid';
    final adb = _ConnectDiscoveryAdb(const [
      MdnsService('adb-unrelated', type, '10.0.0.2:41000'),
      MdnsService(guid, '_adb-tls-pairing._tcp.', '10.0.0.2:37000'),
      MdnsService(guid, type, '10.0.0.2:40045'),
      MdnsService('$guid (2)', type, '10.0.0.2:43357'),
    ]);
    final connections = <String>[];
    final result = await finishAdbPairing(
      adb,
      '10.0.0.2:37000',
      (address) async {
        connections.add(address);
        if (address == '10.0.0.2:40045') {
          throw const SocketException('Connection refused');
        }
        return 'connected to 127.0.0.1:60000';
      },
      pairingOutput: 'Successfully paired to 127.0.0.1:62000 [guid=$guid]',
      attempts: 1,
    );
    expect(connections, ['10.0.0.2:40045', '10.0.0.2:43357']);
    expect(result, '配对并连接成功：10.0.0.2:43357');
  });

  test(
    'GUID allows IPv6 fallback but never chooses an unrelated service',
    () async {
      const type = '_adb-tls-connect._tcp.';
      final adb = _ConnectDiscoveryAdb(const [
        MdnsService('adb-unrelated', type, '10.0.0.2:41000'),
        MdnsService('adb-test', type, '[fe80::2%en1]:37222'),
      ]);
      final result = await finishAdbPairing(
        adb,
        '10.0.0.2:37000',
        (address) async {
          expect(address, '[fe80::2%en1]:37222');
          return 'connected to 127.0.0.1:60000';
        },
        pairingOutput: 'Successfully paired to 127.0.0.1:62000 [guid=adb-test]',
        attempts: 1,
      );
      expect(result, '配对并连接成功：[fe80::2%en1]:37222');
    },
  );

  test('failed auto-connect hides the internal relay port', () async {
    final adb = _ConnectDiscoveryAdb(const [
      MdnsService('adb-test', '_adb-tls-connect._tcp.', '10.0.0.2:37222'),
    ]);
    final result = await finishAdbPairing(
      adb,
      '10.0.0.2:37000',
      (_) async => throw Exception('failed to connect to 127.0.0.1:64702'),
      attempts: 1,
    );
    expect(result, contains('已配对，但自动连接失败：无法建立无线调试连接'));
    expect(result, isNot(contains('127.0.0.1')));
  });

  testWidgets('deferred connection closes the QR dialog and shows a snackbar', (
    tester,
  ) async {
    const name = 'studio-0123456789';
    final adb = _ConnectDiscoveryAdb(const [
      MdnsService(name, '_adb-tls-pairing._tcp.', '10.0.0.2:37000'),
    ]);
    final connected = ValueNotifier<Map<String, String>>({});
    addTearDown(connected.dispose);
    await _openPairing(
      tester,
      PairQrDialog(
        adb: adb,
        serviceName: name,
        onPair: (_, _) async =>
            'Successfully paired to 127.0.0.1:62000 [guid=adb-test]',
        onCompletePairing: (address, output) async {
          expect(address, '10.0.0.2:37000');
          expect(output, contains('[guid=adb-test]'));
          return '已配对，Mjolnir 会继续自动连接。';
        },
        connectedPairedDevices: connected,
        onConnect: (_) async => fail('desktop owns post-pairing reconnection'),
        onPaired: () {},
      ),
    );
    await tester.pump();
    expect(find.byType(QrImageView), findsNothing);
    expect(find.textContaining('会继续自动连接'), findsOneWidget);
    expect(find.textContaining('手动连接'), findsNothing);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    connected.value = {'adb-other': '10.0.0.8:37222'};
    await tester.pump();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    connected.value = {'adb-test': '10.0.0.7:37222'};
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(
      find.descendant(
        of: find.byType(SnackBar),
        matching: find.text('配对并连接成功'),
      ),
      findsOneWidget,
    );
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'pairing and connection progress stay in the dialog until success',
    (tester) async {
      const name = 'studio-0123456789';
      final pairing = Completer<String>();
      final connection = Completer<String>();
      final connected = ValueNotifier<Map<String, String>>({});
      addTearDown(connected.dispose);
      var pairedCount = 0;
      await _openPairing(
        tester,
        PairQrDialog(
          adb: _ConnectDiscoveryAdb(const [
            MdnsService(name, '_adb-tls-pairing._tcp.', '10.0.0.2:37000'),
          ]),
          serviceName: name,
          onPair: (_, _) => pairing.future,
          onCompletePairing: (_, _) => connection.future,
          connectedPairedDevices: connected,
          onConnect: (_) async => fail('not used'),
          onPaired: () => pairedCount++,
        ),
      );
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('已发现手机配对服务，正在完成配对…'), findsOneWidget);
      expect(find.byType(SnackBar), findsNothing);

      pairing.complete('Successfully paired to 10.0.0.2:37000 [guid=adb-test]');
      await tester.pump();
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('配对成功，正在连接手机…'), findsOneWidget);
      expect(find.byType(QrImageView), findsNothing);
      expect(find.byType(SnackBar), findsNothing);

      connected.value = {'adb-test': '10.0.0.2:37222'};
      connection.complete('配对并连接成功：10.0.0.2:37222');
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.text('配对并连接成功：10.0.0.2:37222'), findsOneWidget);
      expect(pairedCount, 1);

      // A later update must not enqueue a second success notification.
      connected.value = {'adb-test': '10.0.0.2:40000'};
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.byType(SnackBar), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('closing the waiting dialog leaves the underlying page intact', (
    tester,
  ) async {
    const name = 'studio-0123456789';
    final connected = ValueNotifier<Map<String, String>>({});
    addTearDown(connected.dispose);
    await _openPairing(
      tester,
      PairQrDialog(
        adb: _ConnectDiscoveryAdb(const [
          MdnsService(name, '_adb-tls-pairing._tcp.', '10.0.0.2:37000'),
        ]),
        serviceName: name,
        connectedPairedDevices: connected,
        onPair: (_, _) async =>
            'Successfully paired to 10.0.0.2:37000 [guid=adb-test]',
        onCompletePairing: (_, _) async => '等待手机自动连接',
        onConnect: (_) async => fail('not used'),
        onPaired: () {},
      ),
    );
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text('关闭'));
    await tester.pump();
    connected.value = {'adb-test': '10.0.0.2:37222'};
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(find.text('打开配对'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('pairing dialog renders a QR code', (tester) async {
    final adb = _PairingAdb(serviceName: 'MjolnirTest1234')
      ..matchingAvailable = false;
    await _openPairing(
      tester,
      PairQrDialog(
        adb: adb,
        serviceName: 'MjolnirTest1234',
        pairingCode: '123456',
        onConnect: (_) async => 'connected to 10.0.0.2:5555',
        onPaired: () {},
      ),
    );
    expect(find.byType(QrImageView), findsOneWidget);
    expect(find.text('关闭'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('matches a quoted Bonjour name, not another nearby pairing', (
    tester,
  ) async {
    final adb = _PairingAdb(serviceName: 'studio-0123456789')
      ..nativeOnly = true;
    const qrPassword = 'TestAB123456';
    final qr = adbPairingQrPayload(adb.serviceName, qrPassword);
    final scanned = RegExp(r';P:([^;]+);').firstMatch(qr)!.group(1);
    final expectedPhoneSecret = '"$scanned"';
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => [
        if (!adb.paired)
          {
            'name': '"${adb.serviceName}-other"',
            'type': '_adb-tls-pairing._tcp.',
            'address': '10.0.0.99:37000',
          },
        if (!adb.paired)
          {
            'name': '"${adb.serviceName}" (2).local.',
            'type': '_adb-tls-pairing._tcp.',
            'address': '10.0.0.2:37000',
          },
        if (adb.paired)
          {
            'name': 'adb-connect',
            'type': '_adb-tls-connect._tcp.',
            'address': '10.0.0.2:37222',
          },
      ],
    );
    String? connected;
    await _openPairing(
      tester,
      PairQrDialog(
        adb: adb,
        serviceName: adb.serviceName,
        pairingCode: qrPassword,
        onPair: (address, password) async {
          expect(address, '10.0.0.2:37000');
          if (password != expectedPhoneSecret) {
            return 'Failed: Wrong password';
          }
          adb.paired = true;
          return 'Successfully paired to $address';
        },
        onConnect: (remote) async {
          connected = remote;
          return 'connected to $remote';
        },
        onPaired: () {},
      ),
    );
    await tester.pump();
    expect(connected, '10.0.0.2:37222');
    await tester.pumpWidget(const SizedBox());
  }, skip: !Platform.isMacOS);

  testWidgets('tries raw once if a quoted service rejects both formats', (
    tester,
  ) async {
    final adb = _PairingAdb(serviceName: 'studio-0123456789')
      ..nativeOnly = true;
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => [
        {
          'name': '"${adb.serviceName}"',
          'type': '_adb-tls-pairing._tcp.',
          'address': '10.0.0.2:37000',
        },
      ],
    );
    final codes = <String>[];
    final failure = Exception(
      "error: protocol fault (couldn't read status message)",
    );
    await _openPairing(
      tester,
      PairQrDialog(
        adb: adb,
        serviceName: adb.serviceName,
        pairingCode: 'TestAB123456',
        onPair: (_, code) async {
          codes.add(code);
          throw failure;
        },
        onConnect: (_) async => fail('the phone rejected both variants'),
        onPaired: () => fail('the phone rejected both variants'),
      ),
    );
    await tester.pump();
    expect(codes, ['"TestAB123456"', 'TestAB123456']);
    expect(find.textContaining('可能是配对认证失败或连接中断'), findsOneWidget);
    expect(find.textContaining('配对页面仍然打开'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  }, skip: !Platform.isMacOS);

  testWidgets('tries the second address when Bonjour IPv4 cannot be reached', (
    tester,
  ) async {
    final adb = _PairingAdb(serviceName: 'studio-0123456789')
      ..nativeOnly = true;
    messenger.setMockMethodCallHandler(
      channel,
      (_) async => [
        if (!adb.paired)
          for (final endpoint in ['10.0.0.2:37000', '[fe80::2%en1]:37000'])
            {
              'name': adb.serviceName,
              'type': '_adb-tls-pairing._tcp.',
              'address': endpoint,
            },
        if (adb.paired)
          {
            'name': 'adb-connect',
            'type': '_adb-tls-connect._tcp.',
            'address': '[fe80::2%en1]:37222',
          },
      ],
    );
    final tried = <String>[];
    await _openPairing(
      tester,
      PairQrDialog(
        adb: adb,
        serviceName: adb.serviceName,
        onPair: (remote, _) async {
          tried.add(remote);
          if (tried.length == 1) {
            throw const SocketException('No route to host');
          }
          adb.paired = true;
          return 'Successfully paired to $remote';
        },
        onConnect: (remote) async => 'connected to $remote',
        onPaired: () {},
      ),
    );
    await tester.pump();
    expect(find.textContaining('无法访问手机地址'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pump();
    expect(tried, ['10.0.0.2:37000', '[fe80::2%en1]:37000']);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.textContaining('配对并连接成功：[fe80::2%en1]:37222'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  }, skip: !Platform.isMacOS);

  testWidgets(
    'QR pairing waits for the matching service, pairs and auto-connects',
    (tester) async {
      final adb = _PairingAdb(serviceName: 'MjolnirTest1234')
        ..matchingAvailable = false;
      String? connectedTo;
      var pairedCallback = false;
      await _openPairing(
        tester,
        PairQrDialog(
          adb: adb,
          serviceName: 'MjolnirTest1234',
          pairingCode: '123456',
          onConnect: (remote) async {
            connectedTo = remote;
            return 'connected to $remote';
          },
          onPaired: () => pairedCallback = true,
        ),
      );
      await tester.pump(const Duration(seconds: 2));
      expect(adb.pairingCodes, isEmpty);

      adb.matchingAvailable = true;
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        if (find.textContaining('配对并连接成功').evaluate().isNotEmpty) {
          break;
        }
      }
      expect(adb.pairingCodes, ['123456']);
      expect(connectedTo, '10.0.0.2:5555');
      expect(pairedCallback, isTrue);
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(SnackBar), findsOneWidget);
      expect(find.textContaining('配对并连接成功'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
