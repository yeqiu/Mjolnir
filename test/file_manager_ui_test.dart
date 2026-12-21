import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mjolnir/models/device.dart';
import 'package:mjolnir/pages/device_detail_page.dart';
import 'package:mjolnir/services/mjolnir_workspace.dart';

void main() {
  testWidgets('file actions open a menu and batch operations show progress', (
    tester,
  ) async {
    final temp = Directory.systemTemp.createTempSync('mjolnir-file-ui-');
    addTearDown(() => temp.deleteSync(recursive: true));
    final workspace = (await tester.runAsync(
      () => MjolnirWorkspace.create(temp),
    ))!;
    final script = File('${temp.path}/adb.sh')
      ..writeAsStringSync('''#!/bin/sh
if [ "\$1" = "-s" ]; then shift 2; fi
case "\$1" in
  shell)
    case "\$2" in
      *"find "*)
        echo 'regular file|12|1700000000|/storage/emulated/0/Demo.apk'
        echo 'regular file|24|1700000000|/storage/emulated/0/Other.apk'
        ;;
      *"rm -rf"*)
        sleep 0.12
        ;;
    esac
    ;;
  pull)
    sleep 0.12
    printf 'demo' > "\$3"
    ;;
esac
''');
    expect(
      (await tester.runAsync(() => Process.run('chmod', ['+x', script.path])))!
          .exitCode,
      0,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: DeviceDetailPage(
          device: Device('serial', 'device', '', 'Test Phone'),
          adbPath: script.path,
          workspace: workspace,
        ),
      ),
    );
    await tester.pump();
    await tester.tap(find.text('文件管理'));
    await tester.pump();

    Future<void> waitUntil(bool Function() condition, String description) async {
      for (var i = 0; i < 200; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 20));
        if (condition()) return;
      }
      fail('Timed out waiting for $description');
    }

    await waitUntil(
      () => find.text('Demo.apk').evaluate().isNotEmpty,
      'file list',
    );

    await tester.tap(find.byKey(const ValueKey('file-more-Demo.apk')));
    await tester.pumpAndSettle();
    expect(find.text('复制到本机'), findsOneWidget);
    expect(find.text('重命名'), findsOneWidget);
    expect(find.text('删除'), findsOneWidget);
    expect(workspace.fromAndroid.listSync(), isEmpty);

    await tester.tap(find.text('复制到本机'));
    await tester.pump();
    expect(
      find.byKey(const Key('file-operation-progress')),
      findsOneWidget,
    );
    await waitUntil(
      () => workspace.fromAndroid.listSync().any(
        (entity) => entity.path.endsWith('Demo.apk'),
      ),
      'single file copy',
    );
    await waitUntil(
      () => find
          .byKey(const Key('file-operation-progress'))
          .evaluate()
          .isEmpty,
      'copy completion',
    );

    await tester.tap(find.byKey(const Key('file-select-mode')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('file-select-all')));
    await tester.pump();
    expect(find.text('已选择 2 项'), findsOneWidget);

    await tester.tap(find.byKey(const Key('file-copy-selected')));
    await tester.pump();
    final copyProgress = tester.widget<LinearProgressIndicator>(
      find.byKey(const Key('file-operation-progress')),
    );
    expect(copyProgress.value, 0);
    await waitUntil(
      () => find
          .byKey(const Key('file-operation-progress'))
          .evaluate()
          .isEmpty,
      'batch copy completion',
    );

    await tester.tap(find.byKey(const Key('file-select-mode')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('file-select-all')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('file-delete-selected')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pump();
    final deleteProgress = tester.widget<LinearProgressIndicator>(
      find.byKey(const Key('file-operation-progress')),
    );
    expect(deleteProgress.value, 0);
    await waitUntil(
      () =>
          find
              .byKey(const Key('file-operation-progress'))
              .evaluate()
              .isEmpty &&
          find.byIcon(Icons.refresh).evaluate().isNotEmpty,
      'batch delete completion and refresh',
    );
    expect(find.text('已选择 2 项'), findsNothing);
    await tester.pump(const Duration(seconds: 6));
  });
}
