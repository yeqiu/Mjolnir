import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mjolnir/services/scrcpy_manager.dart';

class NetworkOverrides extends HttpOverrides {}

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();
  final serial = Platform.environment['MJOLNIR_TEST_SERIAL'];
  final adb = Platform.environment['MJOLNIR_TEST_ADB'];

  test(
    'installs scrcpy, starts, stops and restarts',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'mjolnir-scrcpy-test-',
      );
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => temp.path,
          );
      addTearDown(() async {
        await temp.delete(recursive: true);
      });
      final manager = ScrcpyManager();
      if (await manager.executable == null) {
        await HttpOverrides.runWithHttpOverrides(
          () => manager.install(() {}),
          NetworkOverrides(),
        );
      }
      expect(await manager.executable, isNotNull);
      expect(await manager.installedVersion, isNotNull);
      try {
        await manager.start(serial!, adb!);
        expect(manager.running, isTrue);
        await manager.stop();
        expect(manager.running, isFalse);
        await manager.start(serial, adb);
        expect(manager.running, isTrue);
      } finally {
        await manager.stop();
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
    skip: serial == null || adb == null ? 'requires an Android device' : false,
  );
}
