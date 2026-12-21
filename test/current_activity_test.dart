import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mjolnir/services/adb_quick_actions.dart';
import 'package:mjolnir/services/mjolnir_workspace.dart';
import 'package:mjolnir/widgets/current_activity_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'selects the top Activity and reads the corresponding user’s metadata',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'mjolnir-activity-test-',
      );
      addTearDown(() => temp.delete(recursive: true));
      final trace = File('${temp.path}/commands');
      final payload = base64Encode(
        utf8.encode(
          jsonEncode({
            'name': '示例应用',
            'icon': base64Encode([1, 2, 3]),
          }),
        ),
      );
      final adb = File('${temp.path}/fake-adb');
      await adb.writeAsString('''#!/bin/sh
shift 2
printf '%s\\n' "\$*" >> '${trace.path}'
case "\$1:\$2" in
  'shell:dumpsys activity '*)
    echo 'mResumedActivity: ActivityRecord{111 u0 com.old/.Old t1}'
    echo 'topResumedActivity=ActivityRecord{222 u10 com.example/.MainActivity t2}' ;;
  'push:'*) test -s "\$2" ;;
  'shell:chmod '*)
    case "\$2" in *"'com.example' '10'") echo 'MJOLNIR_APP $payload';; *) exit 1;; esac ;;
esac
''');
      expect((await Process.run('chmod', ['+x', adb.path])).exitCode, 0);
      final actions = AdbQuickActions(
        adbPath: adb.path,
        serial: 'test',
        workspace: await MjolnirWorkspace.create(temp),
      );
      final info = await actions.getCurrentActivity();
      expect(info.packageName, 'com.example');
      expect(info.activityName, 'com.example.MainActivity');
      expect(info.appName, '示例应用');
      expect(info.iconBytes, [1, 2, 3]);
      final commands = await trace.readAsLines();
      final path = commands[1].split(' ').last;
      expect(path, startsWith('/data/local/tmp/mjolnir-app-'));
      expect(commands.last, "shell rm '$path'");
      expect(commands, isNot(contains(startsWith('pull '))));

      await trace.writeAsString('');
      expect(
        (await actions.getCurrentActivity(includePresentation: false)).appName,
        isNull,
      );
      expect(await trace.readAsLines(), hasLength(1));
    },
  );

  final device = Platform.environment['MJOLNIR_ACTIVITY_TEST_SERIAL'];
  final adbPath = Platform.environment['MJOLNIR_ACTIVITY_TEST_ADB'];
  test(
    'reads the real foreground app label and PNG without opening it',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'mjolnir-device-activity-',
      );
      addTearDown(() => temp.delete(recursive: true));
      final actions = AdbQuickActions(
        adbPath: adbPath!,
        serial: device!,
        workspace: await MjolnirWorkspace.create(temp),
      );
      final info = await actions.getCurrentActivity();
      expect(info.appName, isNotEmpty);
      expect(info.appName, isNot(info.packageName));
      expect(info.iconBytes?.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
      stdout.writeln(
        '${info.appName} · ${info.packageName} · ${info.activityName}',
      );
    },
    skip: device == null || adbPath == null,
  );

  testWidgets('dialog fields copy their own unmodified value', (tester) async {
    final clipboard = <String>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        clipboard.add((call.arguments as Map)['text'] as String);
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: CurrentActivityDialog(
            info: CurrentActivityInfo(
              packageName: 'com.example',
              activityName: 'com.example.MainActivity',
              appName: '示例应用',
              raw: '',
            ),
          ),
        ),
      ),
    );
    final icon = tester.getRect(find.byType(CircleAvatar));
    final name = tester.getRect(find.text('示例应用'));
    final package = tester.getRect(find.text('com.example'));
    expect(name.left, greaterThan(icon.right));
    expect(package.left, name.left);
    expect(package.top, greaterThan(name.bottom));
    expect(package.top, lessThan(icon.bottom));
    expect(find.text('应用名'), findsNothing);
    expect(find.text('包名'), findsNothing);

    for (final (label, value) in [
      ('应用名', '示例应用'),
      ('包名', 'com.example'),
      ('Activity', 'com.example.MainActivity'),
    ]) {
      await tester.tap(find.text(value));
      await tester.pump();
      expect(clipboard.last, value);
      expect(find.byIcon(Icons.check), findsOneWidget);
      expect(find.text('已复制$label'), findsNothing);
    }
    expect(clipboard, hasLength(3));
  });
}
