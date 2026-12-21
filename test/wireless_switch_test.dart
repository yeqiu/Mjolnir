import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mjolnir/services/network_forward.dart';

void main() {
  final serial = Platform.environment['MJOLNIR_TEST_SERIAL'];
  final adb = Platform.environment['MJOLNIR_TEST_ADB'];
  test(
    'USB authorized device switches to TCP adb and works through tunnel',
    () async {
      final ipOutput = await Process.run(adb!, [
        '-s',
        serial!,
        'shell',
        'ip',
        '-4',
        'addr',
        'show',
        'wlan0',
      ]);
      final match = RegExp(r'\binet\s+(\d+\.\d+\.\d+\.\d+)/')
          .firstMatch('${ipOutput.stdout}');
      expect(match, isNotNull, reason: 'phone must be connected to Wi-Fi');
      final host = match!.group(1)!;
      final tcpip = await Process.run(adb, ['-s', serial, 'tcpip', '5555']);
      expect(tcpip.exitCode, 0);
      await Future<void>.delayed(const Duration(seconds: 2));
      final source = await localInterfaceFor(host);
      expect(source, isNotNull);
      final forward = await NetworkForward.start(
        host: host,
        port: 5555,
        interfaceName: source!,
      );
      try {
        final connected = await Process.run(adb, ['connect', forward.serial]);
        expect('${connected.stdout}'.toLowerCase(), contains('connected'));
        final devices = await Process.run(adb, ['devices']);
        expect('${devices.stdout}', contains(forward.serial));
        final model = await Process.run(adb, [
          '-s',
          forward.serial,
          'shell',
          'getprop',
          'ro.product.model',
        ]);
        expect('${model.stdout}'.trim(), isNotEmpty);
      } finally {
        await Process.run(adb, ['disconnect', forward.serial]);
        await forward.close();
      }
    },
    timeout: const Timeout(Duration(minutes: 1)),
    skip: serial == null || adb == null ? 'requires an Android device' : false,
  );
}
