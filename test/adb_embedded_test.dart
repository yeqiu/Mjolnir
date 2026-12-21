import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mjolnir/main.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('bundled ADB runs without external installation', () async {
    final adb = Adb();
    final version = await adb.run(['version']);
    expect(version, contains('Android Debug Bridge'));
    final devices = await adb.run(['devices', '-l']);
    expect(devices, contains('List of devices attached'));
  });

  test(
    'bundled ADB recovers after the server stops',
    () async {
      final serial = Platform.environment['MJOLNIR_TEST_SERIAL'];
      final adbPath = Platform.environment['MJOLNIR_TEST_ADB'];
      await Process.run(adbPath!, ['kill-server']);
      final devices = await Adb().run(['devices', '-l']);
      expect(devices, contains(serial!));
    },
    skip: Platform.environment['MJOLNIR_TEST_KILL_ADB'] != '1'
        ? 'set MJOLNIR_TEST_KILL_ADB=1 for destructive server recovery test'
        : false,
  );
}
