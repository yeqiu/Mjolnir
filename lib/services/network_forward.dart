import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'process_runner.dart';

/// Proxies an unmodified TCP stream over a specific macOS network interface.
/// Only the local ADB server needs to reach the loopback listener.
class NetworkForward {
  NetworkForward._(this.interfaceName, this._server);

  final String interfaceName;
  final ServerSocket _server;
  final _clients = <Socket>{};
  final _proxies = <Process>{};
  bool _closed = false;
  String? connectionError;

  int get localPort => _server.port;
  String get serial => '127.0.0.1:$localPort';

  static Future<NetworkForward> start({
    required String host,
    required int port,
    required String interfaceName,
  }) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final forward = NetworkForward._(interfaceName, server);
    server.listen((client) => forward._relay(client, host, port));
    return forward;
  }

  Future<void> _relay(Socket client, String host, int port) async {
    _clients.add(client);
    Process? proxy;
    StreamSubscription<List<int>>? requests;
    try {
      // Binding the interface, not just a source IP, also selects scoped LAN
      // routes on Macs with another default route (Ethernet or VPN).
      final active = proxy = await Process.start('/usr/bin/nc', [
        '-v', // macOS nc otherwise omits connect errors from stderr.
        '-b',
        interfaceName,
        '-G',
        '4',
        host,
        '$port',
      ]);
      if (_closed) return;
      _proxies.add(active);
      unawaited(active.stdin.done.catchError((Object _) {}));
      final stderr = active.stderr.transform(utf8.decoder).join();
      requests = client.listen(
        active.stdin.add,
        onDone: () {
          unawaited(active.stdin.close().catchError((Object _) {}));
        },
        onError: (Object _) => active.kill(),
      );
      await client.addStream(active.stdout);
      final errors = (await stderr).trim();
      if (await active.exitCode != 0 && errors.isNotEmpty) {
        connectionError = errors;
      }
      if (!_closed) await client.close();
    } catch (error) {
      if (!_closed) connectionError ??= '$error';
    } finally {
      if (proxy != null) {
        proxy.kill();
        _proxies.remove(proxy);
      }
      client.destroy();
      _clients.remove(client);
      await requests?.cancel();
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final client in _clients) {
      client.destroy();
    }
    for (final proxy in _proxies) {
      proxy.kill();
    }
    await _server.close();
  }
}

Future<String?> localInterfaceFor(String host) async {
  if (!Platform.isMacOS) return null;
  final result = await runProcess('/sbin/route', [
    '-n',
    'get',
    host.contains(':') ? '-inet6' : '-inet',
    host,
  ], timeout: const Duration(seconds: 5));
  if (result.exitCode != 0) return null;
  return RegExp(r'interface:\s*(\S+)').firstMatch('${result.stdout}')?.group(1);
}
