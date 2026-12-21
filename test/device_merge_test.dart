import 'package:flutter_test/flutter_test.dart';
import 'package:mjolnir/main.dart';

void main() {
  const base = 'adb-test-phone._adb-tls-connect._tcp';
  const alias = 'adb-test-phone (2)._adb-tls-connect._tcp';
  Device phone(String serial, [String state = 'device']) =>
      Device(serial, state, 'model:2201123C', '2201123C');

  test('collapses Bonjour aliases and keeps the fully populated phone', () {
    final populated = phone(base)
      ..deviceName = 'Xiaomi 12'
      ..androidVersion = '15'
      ..battery = 64
      ..storageText = '存储 21.6 / 222.6 GiB';
    final merged = mergeDuplicateDevices([phone(alias), populated], {});
    expect(merged, hasLength(1));
    expect(merged.single.serial, base);
    expect(merged.single.displayTitle, 'Xiaomi 12 · 2201123C');
    expect(merged.single.transportLabel, '无线连接');
    expect(merged.single.battery, 64);
    expect(merged.single.storageText, isNotEmpty);
    expect(merged.single.wirelessTransports, {base, alias});
  });

  test(
    'prefers the online collision alias when base is offline or unreadable',
    () {
      final populatedAlias = phone(alias)..androidVersion = '15';
      expect(
        mergeDuplicateDevices([
          phone(base, 'offline'),
          populatedAlias,
        ], {}).single.serial,
        alias,
      );
      expect(
        mergeDuplicateDevices([phone(base), populatedAlias], {}).single.serial,
        alias,
      );
    },
  );

  test(
    'deduplicates a local relay, but not another phone of the same model',
    () {
      final native = phone(base)..hardwareSerial = 'hardware1';
      final relay = phone('127.0.0.1:60000')..hardwareSerial = 'hardware1';
      final other = phone('adb-other-phone._adb-tls-connect._tcp')
        ..hardwareSerial = 'hardware2';
      final merged = mergeDuplicateDevices(
        [native, relay, other],
        {relay.serial: '192.168.1.10:12345'},
      );
      expect(merged.map((device) => device.serial), [
        relay.serial,
        other.serial,
      ]);
      expect(merged.first.wirelessTransports, {base, relay.serial});
    },
  );

  test('handles local-domain aliases without merging similar GUIDs', () {
    final local = phone('$alias.local.');
    final other = phone('adb-test-phone-other._adb-tls-connect._tcp');
    expect(groupMdnsTransports([local, phone(base), other]), hasLength(2));
    final merged = mergeDuplicateDevices([local, phone(base), other], {});
    expect(merged.map((device) => device.serial), [base, other.serial]);
  });

  test('merges USB and wireless ADB entries for the same phone', () {
    final usb = Device('82a0ee09', 'device', 'model:Mi_10', 'Mi 10')
      ..ip = '192.168.21.224';
    final wireless = Device(
      '127.0.0.1:52784',
      'device',
      'model:Mi_10',
      'Mi 10',
    );
    final merged = mergeDuplicateDevices(
      [usb, wireless],
      {'127.0.0.1:52784': '192.168.21.224:5555'},
    );
    expect(merged, hasLength(1));
    expect(merged.single.serial, '82a0ee09');
    expect(merged.single.wirelessConnected, isTrue);
    expect(merged.single.wirelessSerial, '127.0.0.1:52784');
    expect(merged.single.wirelessEndpoint, '192.168.21.224:5555');
  });

  test('does not merge two different IP addresses', () {
    final usb = Device('82a0ee09', 'device', 'model:Mi_10', 'Mi 10')
      ..ip = '192.168.21.224';
    final wireless = Device(
      '192.168.21.230:5555',
      'device',
      'model:Mi_10',
      'Mi 10',
    );
    final merged = mergeDuplicateDevices([usb, wireless], {});
    expect(merged, hasLength(2));
    expect(merged.first.wirelessConnected, isFalse);
  });

  test('merges loopback ADB entries by hardware serial', () {
    final usb = Device('82a0ee09', 'device', 'model:Mi_10', 'Mi 10')
      ..ip = '192.168.21.224'
      ..hardwareSerial = '82a0ee09';
    final forwarded = Device(
      '127.0.0.1:59407',
      'device',
      'model:Mi_10',
      'Mi 10',
    )..hardwareSerial = '82a0ee09';

    final merged = mergeDuplicateDevices([usb, forwarded], {});
    expect(merged, hasLength(1));
    expect(merged.single.wirelessConnected, isTrue);
    expect(merged.single.wirelessSerial, '127.0.0.1:59407');
  });

  test('prefers the current app forward over a stale loopback entry', () {
    final usb = Device('82a0ee09', 'device', 'model:Mi_10', 'Mi 10')
      ..ip = '192.168.21.224'
      ..hardwareSerial = '82a0ee09';
    final stale = Device('127.0.0.1:59407', 'device', 'model:Mi_10', 'Mi 10')
      ..hardwareSerial = '82a0ee09';
    final owned = Device('127.0.0.1:60312', 'device', 'model:Mi_10', 'Mi 10')
      ..hardwareSerial = '82a0ee09';

    final merged = mergeDuplicateDevices(
      [usb, stale, owned],
      {'127.0.0.1:60312': '192.168.21.224:5555'},
    );
    expect(merged, hasLength(1));
    expect(merged.single.wirelessSerial, '127.0.0.1:60312');
    expect(merged.single.wirelessEndpoint, '192.168.21.224:5555');
  });

  test('hides stale offline loopback ADB entries', () {
    final usb = Device('82a0ee09', 'device', 'model:Mi_10', 'Mi 10')
      ..ip = '192.168.21.224'
      ..hardwareSerial = '82a0ee09';
    final stale = Device('127.0.0.1:59407', 'offline', 'model:Mi_10', 'Mi 10');

    final merged = mergeDuplicateDevices([usb, stale], {});
    expect(merged, hasLength(1));
    expect(merged.single.serial, '82a0ee09');
  });

  test('does not show offline network or emulator transports', () {
    final emulator = Device(
      'emulator-5554',
      'offline',
      'product:sdk_gphone64 model:sdk_gphone64_x86_64',
      'sdk gphone64 x86 64',
    );
    final network = Device(
      '192.168.1.50:5555',
      'offline',
      'model:Phone',
      'Phone',
    );

    final merged = mergeDuplicateDevices([emulator, network], {});
    expect(merged, isEmpty);
  });
}
