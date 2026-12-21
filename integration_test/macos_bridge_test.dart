import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mjolnir/main.dart';
import 'package:mjolnir/pages/device_detail_page.dart';
import 'package:mjolnir/services/macos_bridge.dart';

import 'support/target_adb.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'literal quotes in a Bonjour pairing name match the QR without becoming a home card',
    (tester) async {
      final name =
          'studio-${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}';
      final listener = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
      final registration = await Process.start('/usr/bin/dns-sd', [
        '-R',
        '"$name"',
        '_adb-tls-pairing._tcp',
        'local.',
        '${listener.port}',
      ]);
      try {
        registration.stdout.drain<void>();
        registration.stderr.drain<void>();
        final deadline = DateTime.now().add(const Duration(seconds: 12));
        while (DateTime.now().isBefore(deadline)) {
          final services = await macosBonjourServices();
          if (services.any(
            (entry) =>
                entry.name == '"$name"' &&
                entry.isPairing &&
                entry.address.endsWith(':${listener.port}'),
          )) {
            await tester.pumpWidget(
              MaterialApp(
                home: DesktopHome(
                  onTheme: (_) {},
                  theme: ThemeMode.system,
                  adb: TargetAdb({}),
                ),
              ),
            );
            // Keep the service live while the home refresh runs.
            await tester.pump(const Duration(seconds: 3));
            expect(find.textContaining(name), findsNothing);
            String? attemptedEndpoint;
            await tester.pumpWidget(
              MaterialApp(
                home: PairQrDialog(
                  adb: Adb(),
                  serviceName: name,
                  onPair: (remote, _) async {
                    attemptedEndpoint = remote;
                    return 'Failed: Wrong password';
                  },
                  onConnect: (_) async => fail('test service never pairs'),
                  onPaired: () => fail('test service never pairs'),
                ),
              ),
            );
            final pairingDeadline = DateTime.now().add(
              const Duration(seconds: 6),
            );
            while (attemptedEndpoint == null &&
                DateTime.now().isBefore(pairingDeadline)) {
              await tester.pump(const Duration(milliseconds: 120));
              await Future<void>.delayed(const Duration(milliseconds: 120));
            }
            expect(attemptedEndpoint, endsWith(':${listener.port}'));
            await tester.pumpWidget(const SizedBox());
            return;
          }
          await Future<void>.delayed(const Duration(milliseconds: 250));
        }
        fail('Bonjour did not resolve the test pairing service');
      } finally {
        registration.kill();
        await registration.exitCode;
        await listener.close();
      }
    },
    skip: !Platform.isMacOS,
  );

  testWidgets('bundled ADB surfaces upstream pairing port refusal', (
    tester,
  ) async {
    final unused = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = unused.port;
    await unused.close();
    final adb = Adb();
    await expectLater(
      adb.pair('127.0.0.1:$port', '123456'),
      throwsA(
        isA<StateError>().having(
          (error) => describePairFailure(error.toString()),
          'diagnostic',
          contains('手机拒绝了配对连接'),
        ),
      ),
    );
  }, skip: !Platform.isMacOS);

  final serial = Platform.environment['MJOLNIR_TEST_SERIAL'];
  testWidgets('detail-page cast fronts scrcpy and can be stopped', (
    tester,
  ) async {
    final adb = TargetAdb({serial!});
    final model = await adb.run([
      '-s',
      serial,
      'shell',
      'getprop',
      'ro.product.model',
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: DesktopHome(onTheme: (_) {}, theme: ThemeMode.system, adb: adb),
      ),
    );
    Future<void> waitFor(
      Finder finder, {
      Duration timeout = const Duration(seconds: 25),
    }) async {
      final until = DateTime.now().add(timeout);
      while (finder.evaluate().isEmpty && DateTime.now().isBefore(until)) {
        await tester.pump(const Duration(milliseconds: 150));
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
      expect(finder, findsAtLeastNWidgets(1));
    }

    final card = find.textContaining(model.replaceAll('_', ' '));
    await waitFor(card);
    await tester.tap(card.first);
    final cast = find.byTooltip('投屏/控制');
    await waitFor(cast);
    await tester.pumpAndSettle();
    final device = tester
        .widget<DeviceDetailPage>(find.byType(DeviceDetailPage))
        .device;
    final wireless = find.byTooltip('切换无线');
    expect(find.text('无线已连接'), findsNothing);
    if (device.wirelessConnected || isAdbWirelessSerial(device.serial)) {
      expect(wireless, findsNothing);
    } else {
      expect(wireless, findsOneWidget);
      expect(tester.getSize(cast), tester.getSize(wireless));
    }

    final app = File(Platform.resolvedExecutable).parent.parent.parent;
    final temp = await Directory.systemTemp.createTemp('mjolnir-focus-test-');
    final probe = File('${temp.path}/frontmost.swift')
      ..writeAsStringSync('''
import AppKit
print(NSWorkspace.shared.frontmostApplication?.localizedName ?? "")
''');
    Future<String> frontmost() async =>
        '${(await Process.run('/usr/bin/swift', [probe.path])).stdout}'.trim();
    try {
      final activated = await Process.run('/usr/bin/open', ['-a', app.path]);
      expect(activated.exitCode, 0, reason: '${activated.stderr}');
      expect(await frontmost(), 'Mjolnir');
      await tester.tap(cast);
      await waitFor(find.byTooltip('正在投屏'));
      expect((await frontmost()).toLowerCase(), 'scrcpy');
      await Process.run('/usr/bin/open', ['-a', app.path]);
      expect(
        await frontmost(),
        'Mjolnir',
        reason: 'scrcpy must not remain always on top',
      );
      await tester.tap(find.byTooltip('返回设备列表'));
      final stop = find.byWidgetPredicate(
        (widget) =>
            widget is IconButton &&
            widget.tooltip == '停止投屏' &&
            widget.onPressed != null,
      );
      await waitFor(stop);
      await tester.pumpAndSettle();
      await tester.tap(stop);
      await waitFor(find.textContaining('scrcpy：已安装'));
      await tester.pumpAndSettle();
    } finally {
      await tester.pumpWidget(const SizedBox());
      await temp.delete(recursive: true);
    }
  }, skip: !Platform.isMacOS || serial == null);
}
