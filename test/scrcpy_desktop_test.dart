import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mjolnir/main.dart';
import 'package:mjolnir/services/mjolnir_workspace.dart';
import 'package:mjolnir/services/scrcpy_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestAdb extends Adb {
  @override
  Future<String> get path async => 'unused';

  @override
  Future<String> run(List<String> args) async => switch (args.first) {
    'devices' => 'List of devices attached\nphone device model:Test_Phone\n',
    _ => '',
  };
}

class _TestScrcpy extends ScrcpyManager {
  final attempts = <Completer<void>>[];
  var browserOpens = 0;

  @override
  Future<void> openProjectPage() async => browserOpens++;

  @override
  Future<File?> get executable async => null;

  @override
  Future<void> install(void Function() onChange) async {
    final attempt = Completer<void>();
    attempts.add(attempt);
    installing = true;
    progress = '下载 scrcpy';
    downloadReceived = 1 << 20;
    downloadTotal = 4 << 20;
    onChange();
    try {
      await attempt.future;
    } finally {
      installing = false;
      progress = null;
      downloadTotal = null;
      downloadReceived = 0;
      onChange();
    }
  }
}

void main() {
  testWidgets(
    'home opens GitHub and shows byte progress and retryable failure',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final manager = _TestScrcpy();
      await tester.pumpWidget(
        MaterialApp(
          home: DesktopHome(
            onTheme: (_) {},
            theme: ThemeMode.system,
            adb: _TestAdb(),
            scrcpy: manager,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('scrcpy-github-link')));
      expect(manager.browserOpens, 1);
      final cast = find.byTooltip('投屏/控制');
      await tester.tap(cast);
      await tester.pump();
      expect(find.text('下载 scrcpy · 25% (1.0 MB / 4.0 MB)'), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        .25,
      );

      manager.attempts.first.completeError(
        ScrcpyInstallException('下载 scrcpy', '连接超时'),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(find.text('scrcpy 下载或安装失败'), findsOneWidget);
      expect(find.text('下载 scrcpy 失败：连接超时'), findsOneWidget);
      await tester.tap(find.text('打开 GitHub'));
      expect(manager.browserOpens, 2);
      await tester.tap(find.text('重试'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(manager.attempts, hasLength(2));
      manager.attempts.last.completeError(
        ScrcpyInstallException('安装 scrcpy', '解压失败'),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'device detail shows the same progress and installation failure',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final workspace = await tester.runAsync(() async {
        final temp = await Directory.systemTemp.createTemp(
          'mjolnir-scrcpy-desktop-',
        );
        addTearDown(() => temp.delete(recursive: true));
        return MjolnirWorkspace.create(temp);
      });
      final manager = _TestScrcpy();
      await tester.pumpWidget(
        MaterialApp(
          home: DesktopHome(
            onTheme: (_) {},
            theme: ThemeMode.system,
            adb: _TestAdb(),
            scrcpy: manager,
            workspace: workspace,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Card).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('投屏/控制'));
      await tester.pump();
      expect(find.textContaining('下载 scrcpy · 25%'), findsOneWidget);
      manager.attempts.single.completeError(
        ScrcpyInstallException('安装 scrcpy', '磁盘空间不足'),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('scrcpy 下载或安装失败'), findsOneWidget);
      expect(find.textContaining('磁盘空间不足'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    },
  );
}
