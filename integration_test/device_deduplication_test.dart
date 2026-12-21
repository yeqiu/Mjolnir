import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mjolnir/main.dart';
import 'package:mjolnir/services/device_info_parser.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final guid = Platform.environment['MJOLNIR_TEST_DUPLICATE_GUID'];
  testWidgets('desktop shows one complete card for native Bonjour aliases', (
    tester,
  ) async {
    final adb = Adb();
    final entries = parseAdbDevices(await adb.run(['devices', '-l']));
    final aliases = entries
        .where(
          (entry) =>
              entry.state == 'device' &&
              adbConnectGuidFromSerial(entry.serial) == guid,
        )
        .toList();
    expect(aliases.length, greaterThanOrEqualTo(2));
    final serial = aliases.first.serial;
    final model = aliases.first.model;
    final name = await adb.run([
      '-s',
      serial,
      'shell',
      'settings',
      'get',
      'global',
      'device_name',
    ]);
    final version = await adb.run([
      '-s',
      serial,
      'shell',
      'getprop',
      'ro.build.version.release',
    ]);
    final title = name.isEmpty || name == 'null' || name == model
        ? model
        : '$name · $model';
    SharedPreferences.setMockInitialValues({});
    try {
      await tester.pumpWidget(const MjolnirApp(forceDesktop: true));
      final deadline = DateTime.now().add(const Duration(seconds: 30));
      while (find.text(title).evaluate().isEmpty &&
          DateTime.now().isBefore(deadline)) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.text(title), findsOneWidget);
      final card = find.ancestor(
        of: find.text(title),
        matching: find.byType(Card),
      );
      expect(card, findsOneWidget);
      expect(
        find.descendant(
          of: card,
          matching: find.textContaining('Android $version'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.textContaining('存储')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: card, matching: find.textContaining('电量')),
        findsOneWidget,
      );
      final endpoints = aliases.map(
        (entry) => find.text('${entry.serial} · 无线连接').evaluate().length,
      );
      expect(endpoints.fold(0, (a, b) => a + b), 1);
    } finally {
      await tester.pumpWidget(const SizedBox());
    }
  }, skip: !Platform.isMacOS || guid == null);
}
