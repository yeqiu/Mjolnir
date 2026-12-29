import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mjolnir/pages/app_management_view.dart';
import 'package:mjolnir/services/adb_quick_actions.dart';
import 'package:mjolnir/services/mjolnir_workspace.dart';

const _app = InstalledApp(
  packageName: 'com.example.app',
  userId: 10,
  kind: InstalledAppKind.nonSystem,
  name: '示例应用',
);
const _vendorApp = InstalledApp(
  packageName: 'com.vendor.builtin',
  userId: 10,
  kind: InstalledAppKind.system,
  name: '预装应用',
);
const _systemApp = InstalledApp(
  packageName: 'com.android.settings',
  userId: 10,
  kind: InstalledAppKind.system,
  name: '系统设置',
);

String _appLine(String packageName, String name) =>
    'MJOLNIR_LIST ${base64Encode(utf8.encode(jsonEncode({
      'package': packageName,
      'name': name,
      'icon': base64Encode([1, 2, 3]),
    })))}';

Future<(AdbQuickActions, File)> _fakeAdb(
  String cases, {
  Directory? directory,
}) async {
  final temp = directory ?? await Directory.systemTemp.createTemp('apps-adb-');
  addTearDown(() => temp.delete(recursive: true));
  final trace = File('${temp.path}/commands');
  final adb = File('${temp.path}/adb');
  await adb.writeAsString('''#!/bin/sh
[ "\$1:\$2" = '-s:device' ] || exit 2
shift 2
printf '%s\\n' "\$*" >> '${trace.path}'
case "\$1:\$2" in
$cases
*) exit 2;;
esac
''');
  expect((await Process.run('chmod', ['+x', adb.path])).exitCode, 0);
  return (
    AdbQuickActions(
      adbPath: adb.path,
      serial: 'device',
      workspace: await MjolnirWorkspace.create(temp),
    ),
    trace,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'reads names and icons in one batch for each current-user category',
    () async {
      final (actions, trace) = await _fakeAdb('''
'shell:am get-current-user') echo 10;;
'push:'*) test -s "\$2";;
'shell:chmod '*"'--list' '10' 'nonSystem'")
  echo '${_appLine('com.example.z', 'Zeta')}'
  echo '${_appLine(_app.packageName, 'Alpha')}'
  echo MJOLNIR_LIST_END;;
'shell:chmod '*"'--list' '10' 'system'")
  echo '${_appLine(_systemApp.packageName, _systemApp.name!)}'
  echo MJOLNIR_LIST_END;;
'shell:rm '*) :;;
''');
      final thirdParty = await actions.listInstalledApps(
        InstalledAppKind.nonSystem,
      );
      expect(thirdParty.packageNamesOnly, isFalse);
      expect(thirdParty.apps.map((app) => app.name), ['Alpha', 'Zeta']);
      expect(thirdParty.apps.first.userId, 10);
      expect(thirdParty.apps.first.iconBytes, [1, 2, 3]);
      final system = await actions.listInstalledApps(InstalledAppKind.system);
      expect(system.apps.single.packageName, _systemApp.packageName);
      expect(system.apps.single.kind, InstalledAppKind.system);
      final commands = await trace.readAsLines();
      expect(
        commands.where((cmd) => cmd.contains('app_process')),
        hasLength(2),
      );
      expect(
        commands.where((cmd) => cmd.startsWith('shell rm ')),
        hasLength(2),
      );
    },
  );

  test(
    'incomplete helper response falls back to the requested user and category',
    () async {
      final (actions, trace) = await _fakeAdb('''
'shell:am get-current-user') echo 10;;
'push:'*) :;;
'shell:chmod '*) echo '${_appLine(_app.packageName, _app.name!)}';;
'shell:rm '*) :;;
'shell:pm list packages -s --user 10') echo 'package:${_systemApp.packageName}';;
''');
      final listing = await actions.listInstalledApps(InstalledAppKind.system);
      expect(listing.packageNamesOnly, isTrue);
      expect(listing.apps.single.displayName, _systemApp.packageName);
      expect(listing.apps.single.iconBytes, isNull);
      expect(
        (await trace.readAsLines()).last,
        'shell pm list packages -s --user 10',
      );
    },
  );

  test(
    'only clears cache even when supported help exits with a nonzero code',
    () async {
      final (actions, trace) = await _fakeAdb('''
'shell:cmd package help') echo '  clear [--user USER_ID] [--cache-only] PACKAGE'; exit 255;;
"shell:cmd package clear --user 10 --cache-only '${_app.packageName}'") echo Success;;
''');
      await actions.clearInstalledAppCache(_app);
      expect(await trace.readAsLines(), [
        'shell cmd package help',
        "shell cmd package clear --user 10 --cache-only '${_app.packageName}'",
      ]);
    },
  );

  test('never clears app data when cache-only is unsupported', () async {
    final (actions, trace) = await _fakeAdb('''
'shell:cmd package help') echo '  clear [--user USER_ID] PACKAGE'; exit 255;;
''');
    await expectLater(
      actions.clearInstalledAppCache(_app),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('单独清除缓存'),
        ),
      ),
    );
    expect(await trace.readAsLines(), ['shell cmd package help']);
  });

  test('uninstall is user-scoped and skips the default launcher and protected packages', () async {
    final (actions, trace) = await _fakeAdb('''
'shell:cmd package resolve-activity --brief --user 10 '*) echo 'com.custom.home/.Home';;
"shell:pm list packages -3 --user 10 '${_app.packageName}'") echo 'package:${_app.packageName}';;
"shell:pm uninstall --user 10 '${_app.packageName}'") echo Success;;
''');
    for (final app in [
      _systemApp,
      _vendorApp,
      const InstalledApp(
        packageName: 'com.custom.home',
        userId: 10,
        kind: InstalledAppKind.nonSystem,
      ),
    ]) {
      await expectLater(actions.uninstallInstalledApp(app), throwsStateError);
    }
    await actions.uninstallInstalledApp(_app);
    expect(
      (await trace.readAsLines()).where(
        (cmd) => cmd.startsWith('shell pm uninstall '),
      ),
      ["shell pm uninstall --user 10 '${_app.packageName}'"],
    );
  });

  test('quick actions cannot uninstall a system package matching a third-party prefix', () async {
    final (actions, trace) = await _fakeAdb('''
'shell:am get-current-user') echo 10;;
'shell:cmd package resolve-activity '*) echo 'com.custom.home/.Home';;
"shell:pm list packages -3 --user 10 '${_vendorApp.packageName}'") echo 'package:${_vendorApp.packageName}.addon';;
''');
    await expectLater(
      actions.uninstallApp(
        const CurrentActivityInfo(
          packageName: 'com.vendor.builtin',
          activityName: '.Main',
          raw: '',
        ),
      ),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('不允许卸载系统应用'),
        ),
      ),
    );
    expect(await trace.readAsString(), isNot(contains('uninstall')));
  });

  test('exports the selected user APK using the same validation and naming as quick actions', () async {
    final temp = await Directory.systemTemp.createTemp('apps-export-');
    final apk = File('${temp.path}/source.apk');
    final archive = Archive()
      ..addFile(ArchiveFile('AndroidManifest.xml', 1, [1]));
    await apk.writeAsBytes(ZipEncoder().encodeBytes(archive));
    final (actions, trace) = await _fakeAdb('''
"shell:pm path --user 10 '${_app.packageName}'"|"shell:pm path '${_app.packageName}'")
  echo 'package:/data/app/example/base.apk';;
'shell:dumpsys package '*) echo 'versionName=1.2';;
'pull:/data/app/example/base.apk') cp '${apk.path}' "\$3";;
''', directory: temp);
    final selected = await actions.exportPackageApk(
      _app.packageName,
      userId: _app.userId,
    );
    final current = await actions.exportCurrentApk(
      const CurrentActivityInfo(
        packageName: 'com.example.app',
        activityName: 'com.example.app.Main',
        raw: '',
      ),
    );
    expect(selected.isSplit, isFalse);
    expect(selected.file.path, endsWith('com.example.app_1.2.apk'));
    expect(current.file.path, isNot(selected.file.path));
    expect(await selected.file.readAsBytes(), await current.file.readAsBytes());
    expect(
      await trace.readAsLines(),
      contains("shell pm path --user 10 '${_app.packageName}'"),
    );
  });

  testWidgets('defaults to non-system apps and caches the two categories', (
    tester,
  ) async {
    final actions = _UiActions();
    await _render(tester, actions);
    expect(actions.listCalls, [InstalledAppKind.nonSystem]);
    expect(find.text(_app.name!), findsOneWidget);
    expect(find.text(_app.packageName), findsOneWidget);
    expect(find.text(_systemApp.name!), findsNothing);
    await tester.tap(find.text('系统应用'));
    await tester.pumpAndSettle();
    expect(find.text(_systemApp.name!), findsOneWidget);
    expect(find.text(_app.name!), findsNothing);
    expect(find.text(_vendorApp.name!), findsOneWidget);
    expect(find.byIcon(Icons.delete_outline_rounded), findsNothing);
    expect(find.byTooltip('卸载'), findsNothing);
    expect(find.byTooltip('清除缓存'), findsNWidgets(2));
    expect(find.byTooltip('导出 APK'), findsNWidgets(2));
    await tester.tap(find.text('非系统应用'));
    await tester.pumpAndSettle();
    expect(find.text(_app.name!), findsOneWidget);
    expect(find.byTooltip('卸载'), findsOneWidget);
    expect(actions.listCalls, [
      InstalledAppKind.nonSystem,
      InstalledAppKind.system,
    ]);
  });

  testWidgets(
    'cache clearing and uninstall require confirmation; export does not',
    (tester) async {
      final actions = _UiActions();
      await _render(tester, actions);

      for (final label in ['清除缓存', '卸载']) {
        await tester.tap(find.byTooltip(label));
        await tester.pumpAndSettle();
        expect(find.text('确认$label？'), findsOneWidget);
        expect(actions.operations, isEmpty);
        await tester.tap(find.text('取消'));
        await tester.pumpAndSettle();
        expect(actions.operations, isEmpty);
      }

      await tester.tap(find.byTooltip('清除缓存'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '清除缓存'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(actions.operations, ['clear 10 ${_app.packageName}']);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      actions.clearResult.complete();
      await tester.pumpAndSettle();
      expect(find.text('已清除 ${_app.name} 的缓存'), findsOneWidget);

      await tester.tap(find.byTooltip('导出 APK'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
      expect(actions.operations.last, 'export 10 ${_app.packageName}');
      expect(find.textContaining('APK 已导出'), findsOneWidget);

      await tester.tap(find.byTooltip('卸载'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '卸载'));
      await tester.pumpAndSettle();
      expect(actions.operations.last, 'uninstall 10 ${_app.packageName}');
      expect(find.text(_app.name!), findsNothing);
      expect(find.text('没有找到非系统应用'), findsOneWidget);
    },
  );
}

Future<void> _render(WidgetTester tester, _UiActions actions) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(body: AppManagementView(active: true, actions: actions)),
    ),
  );
  await tester.pumpAndSettle();
}

class _UiActions implements AdbQuickActions {
  final listCalls = <InstalledAppKind>[];
  final operations = <String>[];
  final clearResult = Completer<void>();

  @override
  Future<InstalledAppListing> listInstalledApps(InstalledAppKind kind) async {
    listCalls.add(kind);
    return kind == InstalledAppKind.system
        ? const InstalledAppListing([_systemApp, _vendorApp])
        : const InstalledAppListing([_app]);
  }

  @override
  bool isProtectedApp(String packageName) =>
      packageName == _systemApp.packageName;

  @override
  Future<void> clearInstalledAppCache(InstalledApp app) {
    operations.add('clear ${app.userId} ${app.packageName}');
    return clearResult.future;
  }

  @override
  Future<void> uninstallInstalledApp(InstalledApp app) async {
    operations.add('uninstall ${app.userId} ${app.packageName}');
  }

  @override
  Future<ApkExportResult> exportPackageApk(
    String packageName, {
    int? userId,
  }) async {
    operations.add('export $userId $packageName');
    return ApkExportResult(
      file: File('/example/export.apk'),
      packageName: packageName,
      versionName: null,
      isSplit: false,
      apkNames: ['base.apk'],
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
