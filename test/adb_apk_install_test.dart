import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mjolnir/services/adb_quick_actions.dart';
import 'package:mjolnir/services/mjolnir_workspace.dart';

void main() {
  test('installs APKs and rejects ZIP files', () async {
    final temp = await Directory.systemTemp.createTemp('mjolnir-apk-install-');
    addTearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });
    final workspace = await MjolnirWorkspace.create(temp);
    final apkA = File('${temp.path}/a.apk')..writeAsBytesSync([1, 2, 3]);
    final apkB = File('${temp.path}/b.apk')..writeAsBytesSync([4, 5, 6]);
    final textFile = File('${temp.path}/a.txt')..writeAsStringSync('x');
    final zipFile = File('${temp.path}/split.zip')..writeAsBytesSync([7, 8, 9]);
    final log = File('${temp.path}/adb.log');

    Future<String> writeAdbScript(
      String name,
      String body,
      int exitCode,
    ) async {
      final script = File('${temp.path}/$name');
      await script.writeAsString('''#!/bin/sh
if [ "\$1" = "-s" ]; then shift 2; fi
echo "\$@" >> '${log.path}'
$body
exit $exitCode
''');
      final chmod = await Process.run('chmod', ['+x', script.path]);
      expect(chmod.exitCode, 0);
      return script.path;
    }

    final successAdb = await writeAdbScript(
      'adb-success.sh',
      "echo 'Performing Streamed Install'\necho 'Success'",
      0,
    );
    final failureAdb = await writeAdbScript(
      'adb-failure.sh',
      "echo 'Failure [INSTALL_FAILED_ALREADY_EXISTS: Attempt to re-install com.example without first uninstalling.]'",
      1,
    );

    final success = AdbQuickActions(
      adbPath: successAdb,
      serial: 'serial',
      workspace: workspace,
    );
    expect(await success.installApkFiles([apkA]), 'APK 已安装');
    expect(await log.readAsString(), contains('install ${apkA.path}'));

    await log.writeAsString('');
    expect(await success.installApkFiles([apkA, apkB]), '已安装 2 个 APK');
    final multipleLog = await log.readAsString();
    expect(multipleLog, contains('install-multiple'));
    expect(multipleLog, contains(apkA.path));
    expect(multipleLog, contains(apkB.path));

    await log.writeAsString('');
    for (final unsupported in [textFile, zipFile]) {
      await expectLater(
        success.installApkFiles([unsupported]),
        throwsA(predicate((error) => '$error'.contains('仅支持安装 .apk'))),
      );
    }
    expect(await log.readAsString(), isEmpty);

    final failure = AdbQuickActions(
      adbPath: failureAdb,
      serial: 'serial',
      workspace: workspace,
    );
    await expectLater(
      failure.installApkFiles([apkA]),
      throwsA(predicate((error) => '$error'.contains('设备上已经安装了该应用'))),
    );
  });
}
