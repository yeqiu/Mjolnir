import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mjolnir/services/network_forward.dart';

void main() {
  test('binds the loopback interface and relays full-duplex TCP', () async {
    final target = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(target.close);
    final interface = await localInterfaceFor('127.0.0.1');
    expect(interface, 'lo0');
    final server = target.first;
    final relay = await NetworkForward.start(
      host: '127.0.0.1',
      port: target.port,
      interfaceName: interface!,
    );
    addTearDown(relay.close);
    final localPort = relay.localPort;
    final client = await Socket.connect('127.0.0.1', localPort);
    addTearDown(client.destroy);
    final response = utf8.decoder.bind(client).first;
    client.write('host-to-phone');
    final peer = await server.timeout(const Duration(seconds: 5));
    addTearDown(peer.destroy);
    expect(
      await utf8.decoder.bind(peer).first.timeout(const Duration(seconds: 5)),
      'host-to-phone',
    );
    peer.write('phone-to-host');
    expect(await response.timeout(const Duration(seconds: 5)), 'phone-to-host');
    await relay.close();
    await expectLater(
      Socket.connect('127.0.0.1', localPort),
      throwsA(isA<SocketException>()),
    );
  }, skip: !Platform.isMacOS);

  test('closes the relay with the upstream network error attached', () async {
    final unused = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final unusedPort = unused.port;
    await unused.close();
    final relay = await NetworkForward.start(
      host: '127.0.0.1',
      port: unusedPort,
      interfaceName: 'lo0',
    );
    addTearDown(relay.close);
    final client = await Socket.connect('127.0.0.1', relay.localPort);
    addTearDown(client.destroy);
    await client.drain<void>().timeout(const Duration(seconds: 8));
    expect(relay.connectionError, contains('Connection refused'));
  }, skip: !Platform.isMacOS);

  final host = Platform.environment['MJOLNIR_TEST_WIRELESS_HOST'];
  final port = int.tryParse(
    Platform.environment['MJOLNIR_TEST_WIRELESS_PORT'] ?? '',
  );
  final adb = Platform.environment['MJOLNIR_TEST_ADB'];
  test(
    'forwarded wireless ADB connects from the Wi-Fi interface',
    () async {
      final source = await localInterfaceFor(host!);
      expect(source, isNotNull);
      final forward = await NetworkForward.start(
        host: host,
        port: port!,
        interfaceName: source!,
      );
      try {
        final connect = await Process.run(adb!, ['connect', forward.serial]);
        expect(connect.exitCode, 0);
        expect('${connect.stdout}'.toLowerCase(), contains('connected'));
        final shell = await Process.run(adb, [
          '-s',
          forward.serial,
          'shell',
          'getprop',
          'ro.product.model',
        ]);
        expect(shell.exitCode, 0);
        expect('${shell.stdout}'.trim(), isNotEmpty);
      } finally {
        await Process.run(adb!, ['disconnect', forward.serial]);
        await forward.close();
      }
    },
    skip: host == null || port == null || adb == null
        ? 'requires wireless test device'
        : false,
  );
}
