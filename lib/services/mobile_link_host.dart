import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/device.dart';
import 'adb_media_service.dart';
import 'mjolnir_workspace.dart';
import 'mobile_link_protocol.dart';

/// A desktop-only, authenticated loopback control channel over ADB reverse.
/// The phone submits explicit MediaStore selections; the desktop pulls those
/// files with the existing ADB media reader, independently of the phone UI.
class MobileLinkHost {
  MobileLinkHost({
    required this.runAdb,
    required this.adbPath,
    required this.workspace,
    required this.onDisconnect,
    required this.onFinished,
    this.download,
  });

  final Future<String> Function(List<String>) runAdb;
  final Future<String> Function() adbPath;
  final Future<MjolnirWorkspace> Function() workspace;
  final Future<void> Function(Device) onDisconnect;
  final void Function(Device, MobileTransferProgress, String) onFinished;
  final Future<File> Function(
    Device,
    AdbMediaItem,
    Directory,
    MediaDownloadProgress,
    MediaDownloadCancelToken,
  )?
  download;

  final _sessions = <String, _MobileSession>{};
  final _tokens = <String, _MobileSession>{};
  HttpServer? _server;
  bool _closed = false, _syncing = false, _syncAgain = false;
  int? get localPort => _server?.port;

  void sync(List<Device> devices, {String? reconfigureSerial}) {
    if (_closed) return;
    for (final session in _sessions.values) {
      session.present = false;
    }
    for (final device in devices.where((d) => d.state == 'device')) {
      final session = _sessions.putIfAbsent(device.remarkIdentity, () {
        final session = _MobileSession(device, newMobileLinkToken());
        _tokens[session.token] = session;
        return session;
      });
      if (session.device.serial != device.serial ||
          device.serial == reconfigureSerial) {
        session.configured = false;
      }
      session.device = device;
      session.present = true;
    }
    for (final session in _sessions.values.where((s) => !s.present)) {
      session.configured = false;
      final job = session.job;
      if (job != null && !job.finished) {
        job.disconnected = true;
        job.cancel?.cancel();
      }
    }
    _syncAgain = true;
    if (!_syncing) unawaited(_synchronize());
  }

  Future<void> _synchronize() async {
    _syncing = true;
    try {
      while (_syncAgain && !_closed) {
        _syncAgain = false;
        final active = _sessions.values.where((s) => s.present).toList();
        if (active.isEmpty) continue;
        try {
          if (_server == null) {
            final server = await HttpServer.bind(
              InternetAddress.loopbackIPv4,
              0,
            );
            if (_closed) {
              await server.close(force: true);
              return;
            }
            _server = server;
            server.listen((request) => unawaited(_handle(request)));
          }
        } catch (_) {
          continue;
        }
        // Failure on a phone without the mobile app must not affect pairing or
        // another phone. Refresh periodically repairs lost USB/wireless tunnels.
        await Future.wait(active.map(_configure));
      }
    } finally {
      _syncing = false;
    }
  }

  Future<void> _configure(_MobileSession session) async {
    final serial = session.device.serial;
    final desktopPort = _server?.port;
    if (desktopPort == null || _closed || !session.present) return;
    Future<String> adb(List<String> args) => runAdb(['-s', serial, ...args]);
    bool current() =>
        !_closed && session.present && session.device.serial == serial;
    try {
      final package = await adb(['shell', 'pm', 'path', mobileLinkPackage]);
      if (!current() || !package.startsWith('package:')) {
        session.configured = false;
        return;
      }
      final mapping = await adb(['reverse', '--list']);
      if (!current()) return;
      final expected = 'tcp:$mobileLinkPort tcp:$desktopPort';
      final mapped = mapping
          .split('\n')
          .any((line) => line.trim().endsWith(expected));
      // Reverse mappings can be visible through multiple ADB transports on
      // the same phone even though they were created on the old transport.
      // Rebind when USB/wireless changes rather than trusting the listing.
      if (!mapped || !session.configured) {
        await adb(['reverse', 'tcp:$mobileLinkPort', 'tcp:$desktopPort']);
        if (!current()) return;
        session.configured = false;
      }
      final lastContact = session.lastContact;
      final needsToken =
          lastContact == null ||
          DateTime.now().difference(lastContact) > const Duration(seconds: 15);
      if (!session.configured || session.packagePath != package || needsToken) {
        // A shell-only receiver stores the secret in app-private preferences;
        // it does not start or foreground the Android activity.
        await adb([
          'shell',
          'am',
          'broadcast',
          '--user',
          'current',
          '--include-stopped-packages',
          '-a',
          '$mobileLinkPackage.DESKTOP_LINK',
          '-n',
          '$mobileLinkPackage/.DesktopLinkReceiver',
          '--es',
          'token',
          session.token,
        ]);
        if (!current()) return;
        session.packagePath = package;
        session.configured = true;
      }
    } catch (_) {
      session.configured = false;
    }
  }

  Future<void> _json(
    HttpRequest request,
    int code,
    Map<String, Object?> body,
  ) async {
    request.response.statusCode = code;
    request.response.headers.contentType = ContentType.json;
    request.response.headers.set('cache-control', 'no-store');
    request.response.write(jsonEncode(body));
    await request.response.close();
  }

  Future<Object?> _readJson(HttpRequest request) async {
    const max = 2 * 1024 * 1024;
    final bytes = <int>[];
    await for (final chunk in request.timeout(const Duration(seconds: 10))) {
      if (bytes.length + chunk.length > max) {
        throw const FormatException('选择的文件过多');
      }
      bytes.addAll(chunk);
    }
    return jsonDecode(utf8.decode(bytes));
  }

  Future<void> _handle(HttpRequest request) async {
    try {
      final authorization = request.headers.value(
        HttpHeaders.authorizationHeader,
      );
      final session =
          authorization != null && authorization.startsWith('Bearer ')
          ? _tokens[authorization.substring(7)]
          : null;
      if (_closed || session == null || !session.present) {
        await _json(request, 401, {'error': '未连接 Mjolnir 电脑端'});
        return;
      }
      final device = session.device;
      final wirelessOnly = isAdbWirelessSerial(device.serial);
      final wireless = wirelessOnly || device.wirelessConnected;
      final path = request.uri.path;
      if (request.method == 'GET' && path == '/status') {
        session.lastContact = DateTime.now();
        await _json(request, 200, {
          'version': mobileLinkVersion,
          'computerName': Platform.localHostname,
          'platform': Platform.isMacOS ? 'macOS' : Platform.operatingSystem,
          'usb': !wirelessOnly,
          'wireless': wireless,
          'transfer': session.job?.snapshot.toJson(),
        });
        return;
      }
      if (request.method == 'POST' && path == '/transfer') {
        final body = await _readJson(request);
        if (body is! Map ||
            body['id'] is! String ||
            !RegExp(r'^[A-Za-z0-9_-]{16,64}$').hasMatch(body['id'] as String) ||
            body['items'] is! List) {
          throw const FormatException('无效的传输请求');
        }
        final id = body['id'] as String;
        if (session.job?.id == id) {
          await _json(request, 200, session.job!.snapshot.toJson());
          return;
        }
        if (session.disconnecting || session.job?.finished == false) {
          await _json(request, 409, {'error': '当前已有传输或断开连接操作'});
          return;
        }
        final raw = body['items'] as List;
        if (raw.isEmpty || raw.length > 5000) {
          throw const FormatException('请选择 1 至 5000 项媒体');
        }
        final items = raw.map(mobileMediaFromJson).toList();
        if (items.map((i) => i.contentUri).toSet().length != items.length) {
          throw const FormatException('包含重复媒体');
        }
        if (!session.present) {
          await _json(request, 409, {'error': '设备已断开'});
          return;
        }
        final job = _MobileJob(id, items);
        session.job = job;
        unawaited(_copy(session, job));
        await _json(request, 202, job.snapshot.toJson());
        return;
      }
      if (request.method == 'POST' && path == '/disconnect') {
        if (!wireless ||
            session.disconnecting ||
            session.job?.finished == false) {
          await _json(request, 409, {'error': '当前无法断开无线连接'});
          return;
        }
        session.disconnecting = true;
        await _json(request, 200, {'accepted': true});
        unawaited(
          Future<void>(() async {
            try {
              await onDisconnect(device);
            } catch (_) {
              /* Phone observes actual connection state. */
            } finally {
              session.disconnecting = false;
            }
          }),
        );
        return;
      }
      await _json(request, 404, {'error': '不支持的请求'});
    } on FormatException catch (e) {
      try {
        await _json(request, 400, {'error': e.message});
      } catch (_) {}
    } catch (_) {
      try {
        await _json(request, 500, {'error': '电脑端操作失败'});
      } catch (_) {}
    }
  }

  Future<void> _copy(_MobileSession session, _MobileJob job) async {
    String directory = '';
    try {
      final destination = (await workspace()).fromAndroid;
      directory = destination.path;
      final path = await adbPath();
      for (final item in job.items) {
        if (_closed || job.disconnected || !session.present) {
          job.fail(item, '设备已断开');
          continue;
        }
        job.currentName = item.displayName;
        job.received = 0;
        job.bytes = item.sizeBytes > 0 ? item.sizeBytes : null;
        final cancel = MediaDownloadCancelToken();
        job.cancel = cancel;
        void progress(int received, int? total) {
          job.received = received;
          job.bytes = total;
        }

        try {
          final device = session.device;
          if (download != null) {
            await download!(device, item, destination, progress, cancel);
          } else {
            await AdbMediaService(
              adbPath: path,
              serial: device.serial,
            ).saveToComputer(
              item,
              destination,
              onProgress: progress,
              cancelToken: cancel,
            );
          }
          job.succeeded++;
        } catch (error) {
          job.fail(item, job.disconnected ? '设备已断开' : '$error', count: false);
        } finally {
          job.completed++;
          job.received = 0;
          job.bytes = null;
          job.cancel = null;
        }
      }
    } catch (error) {
      for (final item in job.items.skip(job.completed)) {
        job.fail(item, '$error');
      }
    } finally {
      job.currentName = null;
      job.finished = true;
      if (!_closed) onFinished(session.device, job.snapshot, directory);
    }
  }

  Future<void> close() async {
    _closed = true;
    for (final s in _sessions.values) {
      s.job?.cancel?.cancel();
    }
    final server = _server;
    final port = server?.port;
    _server = null;
    await server?.close(force: true);
    // Remove only this app's own mapping from still-connected transports.
    if (port != null) {
      final expected = 'tcp:$mobileLinkPort tcp:$port';
      await Future.wait(
        _sessions.values.where((s) => s.present && s.configured).map((s) async {
          try {
            final serial = s.device.serial;
            final mappings = await runAdb(['-s', serial, 'reverse', '--list']);
            if (mappings
                .split('\n')
                .any((line) => line.trim().endsWith(expected))) {
              await runAdb([
                '-s',
                serial,
                'reverse',
                '--remove',
                'tcp:$mobileLinkPort',
              ]);
            }
          } catch (_) {}
        }),
      );
    }
  }
}

class _MobileSession {
  _MobileSession(this.device, this.token);
  Device device;
  final String token;
  bool present = false, configured = false, disconnecting = false;
  String? packagePath;
  DateTime? lastContact;
  _MobileJob? job;
}

class _MobileJob {
  _MobileJob(this.id, this.items);
  final String id;
  final List<AdbMediaItem> items;
  int completed = 0, succeeded = 0, failed = 0, received = 0;
  int? bytes;
  String? currentName;
  bool finished = false;
  bool disconnected = false;
  MediaDownloadCancelToken? cancel;
  final errors = <String>[];
  void fail(AdbMediaItem item, String error, {bool count = true}) {
    failed++;
    if (count) completed++;
    if (errors.length < 20) {
      errors.add(
        '${item.displayName}: ${error.length > 250 ? error.substring(0, 250) : error}',
      );
    }
  }

  MobileTransferProgress get snapshot => MobileTransferProgress(
    id: id,
    total: items.length,
    completed: completed,
    succeeded: succeeded,
    failed: failed,
    receivedBytes: received,
    totalBytes: bytes,
    currentName: currentName,
    errors: List.of(errors),
    finished: finished,
  );
}
