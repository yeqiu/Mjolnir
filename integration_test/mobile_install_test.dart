import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mjolnir/main.dart';
import 'package:mjolnir/services/mjolnir_workspace.dart';
import 'package:mjolnir/services/mobile_link_protocol.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/target_adb.dart';

const _probePackage = 'com.yeqiu.mjolnir.installprobe';

class _InstallProbeAdb extends TargetAdb {
  _InstallProbeAdb(String serial) : super({serial});

  @override
  Future<String> run(List<String> args) {
    // Ignore the real companion for this smoke test so it may stay installed.
    // Returning only the probe match also exercises the exact package check.
    if (args.length == 7 &&
        args[2] == 'shell' &&
        args[3] == 'pm' &&
        args[4] == 'list' &&
        args[5] == 'packages' &&
        args[6] == mobileLinkPackage) {
      return super.run([...args.take(6), _probePackage]);
    }
    return super.run(args);
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  final serial = Platform.environment['MJOLNIR_TEST_SERIAL'];
  final fixturePath = Platform.environment['MJOLNIR_TEST_INSTALL_APK'];
  final aaptPath = Platform.environment['MJOLNIR_TEST_AAPT2'];
  testWidgets(
    'desktop button actually installs only the substitute APK on the selected phone',
    (tester) async {
      final resolvedSerial = serial!;
      final apk = File(fixturePath!);
      final badging = await Process.run(aaptPath!, [
        'dump',
        'packagename',
        apk.path,
      ]);
      expect(badging.exitCode, 0, reason: '${badging.stderr}');
      expect('${badging.stdout}'.trim(), _probePackage);
      final adb = _InstallProbeAdb(resolvedSerial);
      Future<String> listing(String package) => adb.run([
        '-s',
        resolvedSerial,
        'shell',
        'pm',
        'list',
        'packages',
        '-f',
        package,
      ]);
      Future<bool> hasProbe() async =>
          (await listing(_probePackage))
              .split('\n')
              .any((line) => line.trim().endsWith('=$_probePackage'));
      expect(
        await hasProbe(),
        isFalse,
        reason: 'Do not overwrite a pre-existing test package',
      );
      Future<String> realCompanion() async =>
          (await listing(mobileLinkPackage))
              .split('\n')
              .where((line) => line.trim().endsWith('=$mobileLinkPackage'))
              .join('\n');
      final before = await realCompanion();
      final temp = await Directory.systemTemp.createTemp(
        'mjolnir-install-integration-',
      );
      SharedPreferences.setMockInitialValues({});
      Future<void> waitFor(Finder finder) async {
        final deadline = DateTime.now().add(const Duration(seconds: 25));
        while (finder.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
          await tester.pump(const Duration(milliseconds: 100));
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        expect(finder, findsOneWidget);
      }

      try {
        final workspace = await MjolnirWorkspace.create(temp);
        final mobile = await Directory('${workspace.root.path}/mobile')
            .create();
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
        final card = find.byType(Card);
        await waitFor(card);
        await tester.tap(card);
        await waitFor(
          find.byTooltip('等待手机端 APK（放入 Downloads/mjolnir/mobile/mjolnir.apk）'),
        );
        await apk.copy('${mobile.path}/mjolnir.apk');
        final install = find.byTooltip('安装 Mjolnir 手机端');
        await waitFor(install);
        await tester.tap(install);
        await waitFor(find.text('APK 已安装，但未检测到 Mjolnir 手机端；请检查 APK。'));
        expect(await hasProbe(), isTrue);
        expect(find.byTooltip('Mjolnir 手机端已安装'), findsNothing);
        expect(await realCompanion(), before);
      } finally {
        await tester.pumpWidget(const SizedBox());
        try {
          if (await hasProbe()) {
            await adb.run(['-s', resolvedSerial, 'uninstall', _probePackage]);
            expect(await hasProbe(), isFalse);
          }
        } finally {
          await temp.delete(recursive: true);
        }
      }
    },
    skip:
        !Platform.isMacOS ||
        serial == null ||
        fixturePath == null ||
        aaptPath == null,
  );
}
