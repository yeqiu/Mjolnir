import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mjolnir/services/adb_file_service.dart';
import 'package:mjolnir/services/adb_quick_actions.dart';
import 'package:mjolnir/services/mjolnir_workspace.dart';

void main() {
  final serial = Platform.environment['MJOLNIR_TEST_SERIAL'];
  final adb = Platform.environment['MJOLNIR_TEST_ADB'];

  test(
    'file manager and quick actions work on device',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'mjolnir-services-test-',
      );
      final workspace = await MjolnirWorkspace.create(temp);
      expect(await workspace.fromAndroid.exists(), isTrue);
      expect(await workspace.screenshots.exists(), isTrue);
      expect(await workspace.recordings.exists(), isTrue);
      final files = AdbFileService(adbPath: adb!, serial: serial!);
      final actions = AdbQuickActions(
        adbPath: adb,
        serial: serial,
        workspace: workspace,
      );
      final remoteDir =
          '${AdbFileService.rootPath}/Mjolnir-service-test-${DateTime.now().microsecondsSinceEpoch}';
      try {
        expect(
          files.normalizePath(AdbFileService.rootPath),
          AdbFileService.rootPath,
        );
        expect(
          () => files.normalizePath('/storage/emulated/0/../data'),
          throwsFormatException,
        );
        expect(() => files.validateName('../bad'), throwsFormatException);
        final rootEntries = await files.listDirectory(AdbFileService.rootPath);
        expect(rootEntries.any((entry) => entry.isDirectory), isTrue);

        await files.createDirectory(
          AdbFileService.rootPath,
          remoteDir.split('/').last,
        );
        final source = File('${temp.path}/upload-source.txt');
        await source.writeAsString('upload to android');
        await files.upload(source, remoteDir);
        var entries = await files.listDirectory(remoteDir);
        expect(
          entries.map((entry) => entry.name),
          contains('upload-source.txt'),
        );
        await files.rename('$remoteDir/upload-source.txt', 'renamed.txt');
        final downloaded = await files.download(
          '$remoteDir/renamed.txt',
          workspace.fromAndroid,
        );
        expect(await downloaded.readAsString(), 'upload to android');
        final localFolder = Directory('${temp.path}/local-folder');
        await localFolder.create();
        await File('${localFolder.path}/nested.txt')
            .writeAsString('nested-content');
        await files.uploadDirectory(localFolder, remoteDir);
        final copiedFolder = await files.copyDirectoryToComputer(
          '$remoteDir/local-folder',
          workspace.fromAndroid,
        );
        expect(
          await File('${copiedFolder.path}/nested.txt').readAsString(),
          'nested-content',
        );
        await files.delete(remoteDir);
        entries = await files.listDirectory(AdbFileService.rootPath);
        expect(
          entries.any((entry) => entry.name == remoteDir.split('/').last),
          isFalse,
        );

        final screenshot = await actions.saveScreenshot();
        expect(await screenshot.length(), greaterThan(100));
        final bytes = await screenshot.openRead(0, 4).first;
        expect(bytes.take(4).toList(), [0x89, 0x50, 0x4E, 0x47]);

        final system = await actions.getSystemInfo();
        final manufacturerResult = await Process.run(adb, [
          '-s',
          serial,
          'shell',
          'getprop',
          'ro.product.manufacturer',
        ]);
        final androidVersionResult = await Process.run(adb, [
          '-s',
          serial,
          'shell',
          'getprop',
          'ro.build.version.release',
        ]);
        expect(
          system.manufacturer.toLowerCase(),
          '${manufacturerResult.stdout}'.trim().toLowerCase(),
        );
        expect(
          system.androidVersion,
          '${androidVersionResult.stdout}'.trim(),
        );

        await Process.run(adb, [
          '-s',
          serial,
          'shell',
          'input',
          'keyevent',
          'KEYCODE_WAKEUP',
        ]);
        await Process.run(adb, [
          '-s',
          serial,
          'shell',
          'wm',
          'dismiss-keyguard',
        ]);
        await Process.run(adb, [
          '-s',
          serial,
          'shell',
          'am',
          'start',
          '-n',
          'com.yeqiu.mjolnir/.MainActivity',
        ]);
        await Future<void>.delayed(const Duration(seconds: 1));
        final activity = await actions.getCurrentActivity();
        expect(activity.packageName, isNotEmpty);
        if (activity.packageName == 'com.yeqiu.mjolnir') {
          final restarted = await actions.clearDataAndRestart(activity);
          expect(restarted.packageName, 'com.yeqiu.mjolnir');
          await Future<void>.delayed(const Duration(seconds: 1));
          final after = await actions.getCurrentActivity();
          expect(after.packageName, 'com.yeqiu.mjolnir');
        }

        Future<List<String>> packagePaths(String packageName) async {
          final result = await Process.run(adb, [
            '-s',
            serial,
            'shell',
            'pm path $packageName',
          ]);
          return '${result.stdout}'
              .split('\n')
              .map((line) => line.trim())
              .where((line) => line.startsWith('package:'))
              .map((line) => line.substring('package:'.length))
              .toList();
        }

        var singlePackage = 'com.android.settings';
        if ((await packagePaths(singlePackage)).length != 1) {
          singlePackage = 'com.android.shell';
        }
        expect(await packagePaths(singlePackage), hasLength(1));
        final singleActivity = CurrentActivityInfo(
          packageName: singlePackage,
          activityName: '$singlePackage.MainActivity',
          raw: '',
        );
        final single = await actions.exportCurrentApk(singleActivity);
        expect(single.isSplit, isFalse);
        expect(single.file.path, endsWith('.apk'));
        expect(await single.file.length(), greaterThan(1000));
        final singleArchive = ZipDecoder().decodeBytes(
          await single.file.readAsBytes(),
          verify: true,
          throwOnError: true,
        );
        expect(
          singleArchive.files.any(
            (entry) => entry.name == 'AndroidManifest.xml',
          ),
          isTrue,
        );
        for (final entry in singleArchive.files) {
          if (!entry.isDirectory) {
            expect(entry.getContent(), isNotNull);
          }
          entry.closeSync();
        }

        final splitPackageResult = await Process.run(adb, [
          '-s',
          serial,
          'shell',
          r'for p in $(pm list packages | cut -d: -f2); do '
              r'n=$(pm path $p | grep -c "^package:"); '
              r'if [ "$n" -gt 1 ]; then echo "$p"; break; fi; done',
        ]);
        String? splitPackage;
        for (final line in '${splitPackageResult.stdout}'.split('\n')) {
          final trimmed = line.trim();
          if (trimmed.isNotEmpty) {
            splitPackage = trimmed;
            break;
          }
        }
        if (splitPackage != null) {
          final splitActivity = CurrentActivityInfo(
            packageName: splitPackage,
            activityName: '$splitPackage.MainActivity',
            raw: '',
          );
          final split = await actions.exportCurrentApk(splitActivity);
          expect(split.isSplit, isTrue);
          expect(split.file.path, endsWith('.zip'));
          expect(split.apkNames.length, greaterThan(1));
          final splitArchive = ZipDecoder().decodeBytes(
            await split.file.readAsBytes(),
            verify: true,
            throwOnError: true,
          );
          final archiveNames = splitArchive.files
              .map((entry) => entry.name)
              .toSet();
          expect(archiveNames, contains('manifest.json'));
          expect(archiveNames, containsAll(split.apkNames));
          final manifestEntry = splitArchive.files.firstWhere(
            (entry) => entry.name == 'manifest.json',
          );
          final manifest = jsonDecode(utf8.decode(manifestEntry.content))
              as Map<String, dynamic>;
          expect(manifest['packageName'], splitActivity.packageName);
          expect(manifest['apks'], split.apkNames);
          for (final entry in splitArchive.files) {
            if (!entry.isDirectory) {
              expect(entry.getContent(), isNotNull);
            }
            entry.closeSync();
          }
        }

        await expectLater(
          actions.exportCurrentApk(
            const CurrentActivityInfo(
              packageName: 'com.mjolnir.not.installed',
              activityName: 'com.mjolnir.not.installed.MainActivity',
              raw: '',
            ),
          ),
          throwsA(
            predicate(
              (error) => '$error'.contains('无法获取当前应用的 APK 安装路径'),
            ),
          ),
        );
        await expectLater(
          actions.uninstallApp(
            const CurrentActivityInfo(
              packageName: 'com.android.settings',
              activityName: 'com.android.settings.Settings',
              raw: '',
            ),
          ),
          throwsA(predicate((error) => '$error'.contains('受保护应用'))),
        );

        final recording = await actions.startScreenRecording();
        await Future<void>.delayed(const Duration(seconds: 2));
        final saved = await actions.stopScreenRecording(recording);
        expect(await saved.length(), greaterThan(0));
      } finally {
        await Process.run(adb, ['-s', serial, 'shell', 'rm -rf $remoteDir']);
        await temp.delete(recursive: true);
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
    skip: serial == null || adb == null ? 'requires device environment' : false,
  );
}
