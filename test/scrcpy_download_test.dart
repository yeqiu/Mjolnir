import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mjolnir/services/scrcpy_manager.dart';

class NetworkOverrides extends HttpOverrides {}

void main() {
  LiveTestWidgetsFlutterBinding.ensureInitialized();

  test(
    'scrcpy installer resumes a partial download and verifies checksum',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'mjolnir-scrcpy-download-',
      );
      final archiveRoot = Directory('${temp.path}/archive-source/scrcpy');
      await archiveRoot.create(recursive: true);
      final binary = File('${archiveRoot.path}/scrcpy');
      await binary.writeAsString('#!/bin/sh\nexit 0\n');
      await Process.run('/bin/chmod', ['700', binary.path]);
      final archive = File('${temp.path}/scrcpy-fake.tar.gz');
      final pack = await Process.run('/usr/bin/tar', [
        '-czf',
        archive.path,
        '-C',
        '${temp.path}/archive-source',
        'scrcpy',
      ]);
      expect(pack.exitCode, 0);
      final bytes = await archive.readAsBytes();
      final checksum = sha256.convert(bytes).toString();
      final arch = (await Process.run('/usr/bin/uname', [
        '-m',
      ])).stdout.toString().trim();
      final label = arch == 'arm64' ? 'aarch64' : 'x86_64';
      final archiveName = 'scrcpy-macos-$label-v9.tar.gz';
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var rangeHeaderSeen = false;
      server.listen((request) async {
        final response = request.response;
        if (request.uri.path == '/releases/latest') {
          final base = 'http://127.0.0.1:${server.port}';
          final body = utf8.encode(
            jsonEncode({
              'tag_name': 'v9.0',
              'assets': [
                {
                  'name': archiveName,
                  'browser_download_url': '$base/archive',
                  'size': bytes.length,
                },
                {
                  'name': 'SHA256SUMS.txt',
                  'browser_download_url': '$base/sums',
                },
              ],
            }),
          );
          response.headers.contentType = ContentType.json;
          response.contentLength = body.length;
          response.add(body);
        } else if (request.uri.path == '/sums') {
          final body = utf8.encode('$checksum  $archiveName\n');
          response.contentLength = body.length;
          response.add(body);
        } else if (request.uri.path == '/archive') {
          final range = request.headers.value(HttpHeaders.rangeHeader);
          var start = 0;
          if (range != null) {
            rangeHeaderSeen = true;
            start = int.parse(
              RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!,
            );
            response.statusCode = 206;
            response.headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes $start-${bytes.length - 1}/${bytes.length}',
            );
          }
          final body = bytes.sublist(start);
          // A chunked response has no Content-Length. For a resumed
          // download, Content-Range still tells us the full archive size.
          final split = body.length ~/ 2;
          response.add(body.sublist(0, split));
          await response.flush();
          await Future<void>.delayed(const Duration(milliseconds: 120));
          response.add(body.sublist(split));
        } else {
          response.statusCode = 404;
        }
        await response.close();
      });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => temp.path,
          );
      final cache = Directory('${temp.path}/scrcpy-download');
      await cache.create(recursive: true);
      final partial = File('${cache.path}/archive.tar.gz');
      await partial.writeAsBytes(bytes.sublist(0, bytes.length ~/ 2));
      final base = 'http://127.0.0.1:${server.port}';
      await File(
        '${cache.path}/metadata.json',
      ).writeAsString(jsonEncode({'url': '$base/archive', 'version': 'v9.0'}));
      try {
        final manager = ScrcpyManager(
          releaseUri: Uri.parse('$base/releases/latest'),
        );
        final fractions = <double>[];
        await HttpOverrides.runWithHttpOverrides(
          () => manager.install(() {
            if (manager.downloadFraction case final value?) {
              fractions.add(value);
            }
          }),
          NetworkOverrides(),
        );
        final halfway = (bytes.length ~/ 2) / bytes.length;
        expect(fractions.first, halfway);
        expect(fractions.any((value) => value > halfway && value < 1), isTrue);
        expect(fractions.last, 1);
        expect(manager.downloadFraction, isNull);
        expect(rangeHeaderSeen, isTrue);
        expect(await manager.executable, isNotNull);
        expect(await manager.installedVersion, 'v9.0');
        await expectLater(
          manager.start('missing-device', '/usr/bin/false'),
          throwsA(isA<StateError>()),
        );
        // Regression: a process that exits just after the old fixed 500ms
        // startup check must still be reported as a startup failure.
        final installed = (await manager.executable)!;
        await installed.writeAsString('#!/bin/sh\nsleep 0.8\nexit 0\n');
        await Process.run('/bin/chmod', ['700', installed.path]);
        await expectLater(
          manager.start('slow-exit-device', '/usr/bin/false'),
          throwsA(isA<StateError>()),
        );
      } finally {
        await server.close(force: true);
        await temp.delete(recursive: true);
      }
    },
    timeout: const Timeout(Duration(minutes: 1)),
  );

  test(
    'a failed release lookup reports the stage and resets installer state',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) {
        request.response.statusCode = HttpStatus.serviceUnavailable;
        request.response.close();
      });
      final manager = ScrcpyManager(
        releaseUri: Uri.http('127.0.0.1:${server.port}', '/releases/latest'),
      );
      await expectLater(
        HttpOverrides.runWithHttpOverrides(
          () => manager.install(() {}),
          NetworkOverrides(),
        ),
        throwsA(
          isA<ScrcpyInstallException>()
              .having((error) => error.stage, 'stage', '获取 scrcpy 版本')
              .having(
                (error) => error.toString(),
                'HTTP error',
                contains('503'),
              ),
        ),
      );
      expect(manager.installing, isFalse);
      expect(manager.progress, isNull);
      expect(manager.downloadFraction, isNull);
    },
  );

  test(
    'installs the official macOS archive in an empty support directory',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'mjolnir-scrcpy-clean-',
      );
      addTearDown(() => temp.delete(recursive: true));
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      messenger.setMockMethodCallHandler(channel, (_) async => temp.path);
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final manager = ScrcpyManager();
      final progress = <double>[];
      await HttpOverrides.runWithHttpOverrides(
        () => manager.install(() {
          if (manager.downloadFraction case final value?) progress.add(value);
        }),
        NetworkOverrides(),
      );
      expect(progress.first, 0);
      expect(progress.last, 1);
      final binary = await manager.executable;
      expect(binary, isNotNull);
      expect(await manager.installedVersion, isNotEmpty);
      final command = await Process.run(binary!.path, ['--version']);
      expect(command.exitCode, 0, reason: '${command.stderr}');
      expect('${command.stdout}', contains('scrcpy'));
    },
    skip:
        Platform.isMacOS &&
            Platform.environment['MJOLNIR_TEST_SCRCPY_DOWNLOAD'] == '1'
        ? false
        : 'requires macOS and opt-in to download the official release',
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
