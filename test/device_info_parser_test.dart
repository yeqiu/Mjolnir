import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mjolnir/services/device_info_parser.dart';

void main() {
  test('parses connected ADB devices with model and transport state', () {
    final devices = parseAdbDevices(
      'List of devices attached\n82a0ee09 device usb:1 product:umi model:Mi_10 transport_id:1\na1b2 offline\n',
    );
    expect(devices, hasLength(2));
    expect(devices.first.serial, '82a0ee09');
    expect(devices.first.model, 'Mi 10');
    expect(devices.last.state, 'offline');
  });

  test('preserves the full Bonjour serial with a collision suffix', () {
    const base = 'adb-test-phone._adb-tls-connect._tcp';
    const alias = 'adb-test-phone (2)._adb-tls-connect._tcp';
    final devices = parseAdbDevices(
      'List of devices attached\n'
      '$alias device product:cupid model:2201123C device:cupid transport_id:13\n'
      '$base device product:cupid model:2201123C device:cupid transport_id:12\n'
      'adb-other-phone (10)._adb-tls-connect._tcp.local. offline\n'
      'USB123 unauthorized\n',
    );
    expect(devices.map((device) => device.serial), [
      alias,
      base,
      'adb-other-phone (10)._adb-tls-connect._tcp.local.',
      'USB123',
    ]);
    expect(devices.map((device) => device.state), [
      'device',
      'device',
      'offline',
      'unauthorized',
    ]);
    expect(devices.first.model, '2201123C');
    expect(devices.first.description, contains('transport_id:13'));
  });

  test('parses mDNS pairing and connect services', () {
    final services = parseMdnsServices(
      'List of discovered mdns services\nphone-1\t_adb-tls-pairing._tcp\t192.168.1.4:37000\nphone-1\t_adb-tls-connect._tcp\t192.168.1.4:5555\n',
    );
    expect(services, hasLength(2));
    expect(services.first.isPairing, isTrue);
    expect(services.last.isPairing, isFalse);
  });

  test('parses WLAN IPv4 address without selecting VPN or loopback', () {
    final ip = parseWlanIp(
      '1: lo: <LOOPBACK> inet 127.0.0.1/8\n13: wlan0: <BROADCAST> inet 192.168.21.224/23 brd 192.168.21.255\n',
    );
    expect(ip, '192.168.21.224');
  });

  test('parses battery, storage and device name', () {
    final stats = parseDeviceStats(
      androidVersion: '13\n',
      batteryOutput: '  level: 19\n  scale: 100\n',
      dfOutput: 'Filesystem 1K-blocks Used Available Use% Mounted on\n/dev/fuse 1048576 524288 524288 50% /storage/emulated\n',
      deviceNameOutput: '小米10\n',
    );
    expect(stats.batteryPercent, 19);
    expect(stats.totalBytes, 1048576 * 1024);
    expect(stats.usedBytes, 524288 * 1024);
    expect(stats.storageLabel, '存储 0.5 / 1.0 GiB');
    expect(stats.deviceName, '小米10');
  });

  test(
    'reads live battery and storage from connected device',
    () async {
      final adb = Platform.environment['MJOLNIR_TEST_ADB'];
      final serial = Platform.environment['MJOLNIR_TEST_SERIAL'];
      Future<String> shell(String command) async =>
          '${(await Process.run(adb!, ['-s', serial!, 'shell', command])).stdout}';
      final stats = parseDeviceStats(
        androidVersion: await shell('getprop ro.build.version.release'),
        batteryOutput: await shell('dumpsys battery'),
        dfOutput: await shell('df -k /storage/emulated/0'),
        deviceNameOutput: await shell('settings get global device_name'),
      );
      expect(stats.batteryPercent, inInclusiveRange(0, 100));
      expect(stats.totalBytes, greaterThan(0));
      expect(stats.usedBytes, greaterThan(0));
      expect(stats.androidVersion, isNotEmpty);
    },
    skip:
        Platform.environment['MJOLNIR_TEST_ADB'] == null ||
            Platform.environment['MJOLNIR_TEST_SERIAL'] == null
        ? 'requires device environment'
        : false,
  );
}
