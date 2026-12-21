import 'package:flutter_test/flutter_test.dart';
import 'package:mjolnir/models/device.dart';
import 'package:mjolnir/services/device_remark_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

Device _phone(String transport, {String? hardware}) =>
    Device(transport, 'device', 'model:2201123C', '2201123C')
      ..deviceName = 'Xiaomi 12'
      ..hardwareSerial = hardware;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'device notes persist across connection changes without changing names',
    () async {
      final usb = _phone('same-phone');
      final wifi = _phone(
        'adb-same (2)._adb-tls-connect._tcp.local.',
        hardware: 'same-phone',
      );
      final changedPort = _phone('192.168.1.8:49001', hardware: 'same-phone');
      final otherPhone = _phone(
        'adb-other._adb-tls-connect._tcp',
        hardware: 'other-phone',
      );
      final store = DeviceRemarkStore();
      await store.load();
      expect(store.listTitleFor(usb), 'Xiaomi 12 · 2201123C');
      await store.save(usb, '  工作手机  ');
      expect(store.listTitleFor(usb), '工作手机(Xiaomi 12 · 2201123C)');
      expect(store.remarkFor(wifi), '工作手机');
      expect(store.remarkFor(changedPort), '工作手机');
      expect(store.remarkFor(otherPhone), isNull);
      expect(wifi.displayTitle, 'Xiaomi 12 · 2201123C');

      final reopened = DeviceRemarkStore();
      await reopened.load();
      expect(reopened.remarkFor(wifi), '工作手机');
      await reopened.save(wifi, '测试设备');
      expect(reopened.remarkFor(usb), '测试设备');
      await reopened.save(changedPort, '  ');
      final afterClear = DeviceRemarkStore();
      await afterClear.load();
      expect(afterClear.remarkFor(usb), isNull);
      expect(afterClear.listTitleFor(wifi), wifi.displayTitle);
    },
  );

  test(
    'a Bonjour collision suffix is not part of the fallback identity',
    () async {
      final base = _phone(
        'adb-test._adb-tls-connect._tcp',
        hardware: 'unknown',
      );
      final alias = _phone('adb-test (2)._adb-tls-connect._tcp.local.');
      final other = _phone('adb-test-other._adb-tls-connect._tcp');
      final store = DeviceRemarkStore();
      await store.load();
      await store.save(base, '手机');
      expect(store.remarkFor(alias), '手机');
      expect(store.remarkFor(other), isNull);
    },
  );

  test('migrates a fallback identity to the hardware identity', () async {
    final fallback = _phone('adb-test-phone._adb-tls-connect._tcp');
    final hardware = _phone('usb-serial', hardware: 'hardware-1');
    final store = DeviceRemarkStore();
    await store.load();
    await store.save(fallback, '迁移备注');
    await store.migrateIdentity(
      fallback.remarkIdentity,
      hardware.remarkIdentity,
    );
    expect(store.remarkFor(hardware), '迁移备注');
    expect(store.remarkFor(fallback), isNull);
    final reopened = DeviceRemarkStore();
    await reopened.load();
    expect(reopened.remarkFor(hardware), '迁移备注');
  });
}
