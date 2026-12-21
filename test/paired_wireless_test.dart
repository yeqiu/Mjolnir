import 'package:flutter_test/flutter_test.dart';
import 'package:mjolnir/services/device_info_parser.dart';
import 'package:mjolnir/services/paired_wireless.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _guid = 'adb-test-guid';
const _connectType = '_adb-tls-connect._tcp.';
const _stale = '10.0.0.2:40000';
const _fresh = '10.0.0.7:40001';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('rechecks for a native Bonjour alias after discovery', () async {
    SharedPreferences.setMockInitialValues({
      PairedWirelessReconnect.preferenceKey: [_guid],
    });
    final reconnect = PairedWirelessReconnect();
    addTearDown(reconnect.dispose);
    const alias = 'adb-test-guid (2)._adb-tls-connect._tcp';
    expect(
      await reconnect.reconnect(
        activeRemotes: {},
        discover: () async => const [MdnsService(_guid, _connectType, _fresh)],
        readActiveRemotes: () async => {alias},
        connect: (_) async => fail('do not open a second transport'),
      ),
      isFalse,
    );
    expect(reconnect.connected.value, {_guid: alias});
  });

  test(
    'successful scan survives no port and reconnects by GUID after restart',
    () async {
      final original = PairedWirelessReconnect();
      final prefs = await SharedPreferences.getInstance();
      expect(
        adbPairingGuid(
          'Successfully paired to 127.0.0.1:63000 [guid=adb-Test-Guid]',
        ),
        _guid,
      );
      await original.finishPairing(_guid, () async {
        // Save the identity before starting foreground network work.
        expect(prefs.getStringList(PairedWirelessReconnect.preferenceKey), [
          _guid,
        ]);
        expect(
          await original.reconnect(
            activeRemotes: {},
            discover: () async => fail('foreground already owns this GUID'),
            connect: (_) async => fail('do not start a duplicate connection'),
          ),
          isFalse,
        );
      });
      original.dispose();

      final restarted = PairedWirelessReconnect();
      addTearDown(restarted.dispose);
      var entries = const <MdnsService>[];
      final tried = <String>[];
      Future<bool> tick([Set<String> active = const {}]) => restarted.reconnect(
        activeRemotes: active,
        discover: () async => entries,
        connect: (endpoint) async {
          tried.add(endpoint);
          if (endpoint != _fresh) return false;
          return true;
        },
      );
      expect(await tick(), isFalse);
      entries = const [
        MdnsService('adb-other-phone', _connectType, '10.0.0.2:39999'),
        MdnsService(_guid, _connectType, _stale),
        MdnsService(_guid, '_adb-tls-pairing._tcp.', '10.0.0.2:39998'),
      ];
      expect(await tick(), isFalse);
      entries = [
        ...entries,
        const MdnsService('adb-test-guid (2)', _connectType, _fresh),
      ];
      expect(await tick(), isTrue);
      expect(tried, [_stale, _fresh]);
      expect(restarted.connected.value, {_guid: _fresh});
      expect(await tick({_fresh}), isFalse);
      expect(tried, [_stale, _fresh]);
    },
  );

  test(
    'disconnect clears the live route; forgetting separately removes the GUID',
    () async {
      SharedPreferences.setMockInitialValues({
        PairedWirelessReconnect.preferenceKey: [_guid],
      });
      final reconnect = PairedWirelessReconnect();
      addTearDown(reconnect.dispose);
      const serial = 'adb-Test-Guid._adb-tls-connect._tcp';
      expect(
        await reconnect.reconnect(
          activeRemotes: {serial},
          discover: () async =>
              fail('the native transport is already connected'),
          connect: (_) async => fail('do not duplicate it'),
        ),
        isFalse,
      );
      expect(reconnect.connected.value, {_guid: serial});
      reconnect.noteDisconnected(serial, serial);
      expect(reconnect.connected.value, isEmpty);
      expect(reconnect.knownGuids, {_guid});
      await reconnect.forgetGuids([_guid]);
      expect(reconnect.knownGuids, isEmpty);
      expect(
        await reconnect.reconnect(
          activeRemotes: {},
          discover: () async => fail('the user explicitly disconnected'),
          connect: (_) async => fail('do not undo a disconnect'),
        ),
        isFalse,
      );
    },
  );
}
