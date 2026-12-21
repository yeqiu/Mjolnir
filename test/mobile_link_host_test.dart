import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mjolnir/models/device.dart';
import 'package:mjolnir/services/adb_media_service.dart';
import 'package:mjolnir/services/mjolnir_workspace.dart';
import 'package:mjolnir/services/mobile_link_host.dart';
import 'package:mjolnir/services/mobile_link_protocol.dart';

void main() {
  test('authorized reverse channel pulls only selected media and reports completion', () async {
    final temp = await Directory.systemTemp.createTemp('mjolnir-mobile-host-');
    final workspace = await MjolnirWorkspace.create(temp);
    final tokenReady = Completer<String>();
    final resume = Completer<void>();
    final result = Completer<MobileTransferProgress>();
    final interrupted = Completer<MobileTransferProgress>();
    final activeCancel = Completer<MediaDownloadCancelToken>();
    final finishInterruptedRead = Completer<void>();
    var simulateUnplug = false;
    final disconnect = Completer<Device>();
    final downloaded = <String>[];
    final reverseSerials = <String>[];
    String mapping = '';
    final host = MobileLinkHost(
      runAdb: (args) async {
        if (args.contains('pm')) return 'package:/test/base.apk';
        if (args.contains('--list')) return mapping;
        if (args.contains('--remove')) {
          mapping = '';
          return '';
        }
        if (args.contains('reverse')) {
          reverseSerials.add(args[1]);
          mapping = 'test ${args[3]} ${args[4]}';
          return '';
        }
        if (args.contains('broadcast')) {
          if (!tokenReady.isCompleted) tokenReady.complete(args.last);
          return '';
        }
        throw StateError('unexpected command');
      },
      adbPath: () async => 'unused',
      workspace: () async => workspace,
      onDisconnect: (d) async {
        disconnect.complete(d);
      },
      onFinished: (_, progress, dir) {
        expect(dir, workspace.fromAndroid.path);
        (simulateUnplug ? interrupted : result).complete(progress);
      },
      download: (_, item, destination, progress, cancel) async {
        downloaded.add(item.id);
        if (simulateUnplug) {
          activeCancel.complete(cancel);
          await finishInterruptedRead.future;
          if (cancel.isCancelled) throw const MediaDownloadCancelled();
        }
        progress(1, 2);
        await resume.future;
        if (item.id == '2') throw StateError('file gone');
        return File('${destination.path}/${item.displayName}')
            .writeAsBytes([1, 2]);
      },
    );
    addTearDown(() async {
      await host.close();
      await temp.delete(recursive: true);
    });
    final device = Device(
      'adb-test._adb-tls-connect._tcp',
      'device',
      '',
      'test',
    )..hardwareSerial = 'test-serial';
    host.sync([device]);
    final token = await tokenReady.future.timeout(const Duration(seconds: 5));
    final http = HttpClient();
    addTearDown(() => http.close(force: true));
    Future<(int, Map<String, dynamic>)> call(
      String method,
      String uri, {
      String? key,
      Map<String, Object?>? body,
    }) async {
      final req = await http.openUrl(
        method,
        Uri.http('127.0.0.1:${host.localPort}', uri),
      );
      if (key != null) {
        req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
      }
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close();
      return (
        res.statusCode,
        jsonDecode(await res.transform(utf8.decoder).join())
            as Map<String, dynamic>,
      );
    }

    expect((await call('GET', '/status')).$1, 401);
    final info = MobileConnectionInfo.fromJson(
      (await call('GET', '/status', key: token)).$2,
    );
    expect(info.wireless, isTrue);
    expect(info.usb, isFalse);
    const image = AdbMediaItem(
      id: '1',
      displayName: 'test.png',
      mimeType: 'image/png',
      type: AdbMediaType.image,
      sizeBytes: 2,
      dateAddedSeconds: 0,
    );
    const video = AdbMediaItem(
      id: '2',
      displayName: 'test.mp4',
      mimeType: 'video/mp4',
      type: AdbMediaType.video,
      sizeBytes: 2,
      dateAddedSeconds: 0,
    );
    final invalid = {
      'id': newMobileLinkToken(),
      'items': [
        ...[mobileMediaJson(image)..['id'] = '1; invalid'],
      ],
    };
    expect(
      (await call('POST', '/transfer', key: token, body: invalid)).$1,
      400,
    );
    final jobId = newMobileLinkToken();
    final args = {
      'id': jobId,
      'items': [mobileMediaJson(image), mobileMediaJson(video)],
    };
    expect((await call('POST', '/transfer', key: token, body: args)).$1, 202);
    expect((await call('POST', '/transfer', key: token, body: args)).$1, 200);
    expect((await call('POST', '/disconnect', key: token)).$1, 409);
    resume.complete();
    final finished = await result.future.timeout(const Duration(seconds: 5));
    expect(finished.succeeded, 1);
    expect(finished.failed, 1);
    expect(finished.finished, isTrue);
    expect(downloaded, ['1', '2']);
    expect(
      await File('${workspace.fromAndroid.path}/test.png').exists(),
      isTrue,
    );
    expect(
      await File('${workspace.fromAndroid.path}/test.mp4').exists(),
      isFalse,
    );
    final status = MobileConnectionInfo.fromJson(
      (await call('GET', '/status', key: token)).$2,
    );
    expect(status.transfer?.id, jobId);
    expect(status.transfer?.finished, isTrue);
    // Keeping the same physical phone and an apparently identical mapping
    // still requires rebinding when switching between ADB transports.
    final usb = Device('test-serial', 'device', '', 'test')
      ..hardwareSerial = 'test-serial'
      ..wirelessConnected = true;
    host.sync([usb]);
    for (var i = 0; i < 50 && !reverseSerials.contains(usb.serial); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(reverseSerials, containsAllInOrder([device.serial, usb.serial]));
    final dual = MobileConnectionInfo.fromJson(
      (await call('GET', '/status', key: token)).$2,
    );
    expect(dual.usb, isTrue);
    expect(dual.wireless, isTrue);
    host.sync([device]);
    for (var i = 0; i < 50 && reverseSerials.length < 3; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(
      reverseSerials,
      containsAllInOrder([device.serial, usb.serial, device.serial]),
    );
    expect((await call('POST', '/disconnect', key: token)).$1, 200);
    expect(
      await disconnect.future.timeout(const Duration(seconds: 5)),
      same(device),
    );

    // No manual disconnect request occurs when the cable/network is lost.
    // Stop the active file and fail the remaining items without starting them.
    simulateUnplug = true;
    downloaded.clear();
    final nextJob = newMobileLinkToken();
    expect(
      (await call(
        'POST',
        '/transfer',
        key: token,
        body: {
          'id': nextJob,
          'items': [mobileMediaJson(image), mobileMediaJson(video)],
        },
      )).$1,
      202,
    );
    final cancel = await activeCancel.future.timeout(
      const Duration(seconds: 5),
    );
    host.sync([]);
    expect(cancel.isCancelled, isTrue);
    host.sync([device]); // Even a quick reconnect must not silently restart.
    finishInterruptedRead.complete();
    final failed = await interrupted.future.timeout(const Duration(seconds: 5));
    expect(downloaded, ['1']);
    expect(failed.completed, 2);
    expect(failed.succeeded, 0);
    expect(failed.failed, 2);
    expect(failed.errors.every((error) => error.contains('设备已断开')), isTrue);
    final reconnected = MobileConnectionInfo.fromJson(
      (await call('GET', '/status', key: token)).$2,
    );
    expect(reconnected.transfer?.id, nextJob);
    expect(reconnected.transfer?.finished, isTrue);
  });
}
