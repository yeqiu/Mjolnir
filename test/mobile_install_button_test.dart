import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mjolnir/services/mobile_link_protocol.dart';
import 'package:mjolnir/widgets/mobile_install_button.dart';

Finder _button(String tooltip) => find.byWidgetPredicate(
  (widget) => widget is IconButton && widget.tooltip == tooltip,
);

void main() {
  testWidgets(
    'retries probes and follows external install/uninstall and APK changes',
    (tester) async {
      final temp = Directory.systemTemp.createTempSync(
        'mjolnir-install-widget-',
      );
      addTearDown(() => temp.deleteSync(recursive: true));
      final apk = File('${temp.path}/mjolnir.apk');
      var installed = false;
      var probes = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MobileInstallButton(
              serial: 'test-phone',
              online: true,
              busy: false,
              apk: apk,
              runAdb: (args) async {
                expect(args, [
                  '-s',
                  'test-phone',
                  'shell',
                  'pm',
                  'list',
                  'packages',
                  mobileLinkPackage,
                ]);
                if (++probes == 1) throw StateError('temporarily offline');
                return installed
                    ? 'package:$mobileLinkPackage'
                    : 'package:$mobileLinkPackage.other';
              },
              install: (_) async =>
                  fail('This test only changes package state externally'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.byTooltip('等待手机端 APK（放入 Downloads/mjolnir/mobile/mjolnir.apk）'),
        findsOneWidget,
      );
      apk.writeAsStringSync('placeholder');
      await tester.pump(const Duration(seconds: 15));
      await tester.pumpAndSettle();
      expect(find.byTooltip('安装 Mjolnir 手机端'), findsOneWidget);
      installed = true;
      await tester.pump(const Duration(seconds: 15));
      await tester.pumpAndSettle();
      final found = find.byTooltip('Mjolnir 手机端已安装');
      expect(found, findsOneWidget);
      expect(
        tester.widget<IconButton>(_button('Mjolnir 手机端已安装')).onPressed,
        isNull,
      );
      installed = false;
      await tester.pump(const Duration(seconds: 15));
      await tester.pumpAndSettle();
      expect(
        tester.widget<IconButton>(_button('安装 Mjolnir 手机端')).onPressed,
        isNotNull,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'install prevents duplicate clicks and verifies the expected package',
    (tester) async {
      final temp = Directory.systemTemp.createTempSync(
        'mjolnir-install-widget-',
      );
      addTearDown(() => temp.deleteSync(recursive: true));
      final apk = File('${temp.path}/mjolnir.apk')
        ..writeAsStringSync('placeholder');
      var installed = false;
      final installs = <Completer<String>>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MobileInstallButton(
              serial: 'test-phone',
              online: true,
              busy: false,
              apk: apk,
              runAdb: (_) async =>
                  installed ? 'package:$mobileLinkPackage' : '',
              install: (file) {
                expect(file.path, apk.path);
                final result = Completer<String>();
                installs.add(result);
                return result.future;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final install = find.byTooltip('安装 Mjolnir 手机端');
      await tester.tap(install);
      await tester.tap(install);
      expect(installs, hasLength(1));
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(_button('正在安装 APK')).onPressed, isNull);
      installs.first.completeError(StateError('测试安装失败'));
      await tester.pumpAndSettle();
      expect(find.textContaining('安装失败：'), findsOneWidget);
      expect(install, findsOneWidget);

      await tester.tap(install);
      installs[1].complete('APK 已安装');
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(find.text('APK 已安装，但未检测到 Mjolnir 手机端；请检查 APK。'), findsOneWidget);
      expect(find.byTooltip('Mjolnir 手机端已安装'), findsNothing);

      await tester.tap(install);
      installed = true;
      installs[2].complete('APK 已安装');
      await tester.pumpAndSettle();
      expect(find.byTooltip('Mjolnir 手机端已安装'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
