import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/device.dart';
import 'device_info_parser.dart';

export '../models/device.dart'
    show adbConnectGuidFromSerial, adbMdnsNameHasQuotes, normalizeAdbMdnsName;

String? adbPairingGuid(String output) {
  final value = RegExp(r'\[guid=([a-zA-Z0-9][a-zA-Z0-9._-]{0,127})\]')
      .firstMatch(output)
      ?.group(1);
  return value == null ? null : normalizeAdbMdnsName(value);
}

List<String> adbConnectCandidates(
  Iterable<MdnsService> services, {
  required String? guid,
  String? pairingAddress,
}) {
  final pairingHost = pairingAddress == null
      ? null
      : endpointHost(pairingAddress).toLowerCase();
  final sameHost = <String>{};
  final alternateHosts = <String>{};
  for (final service in services) {
    if (!service.type.contains('_adb-tls-connect._tcp') ||
        service.address == pairingAddress) {
      continue;
    }
    final samePairingHost =
        endpointHost(service.address).toLowerCase() == pairingHost;
    if (guid == null
        ? !samePairingHost
        : normalizeAdbMdnsName(service.name) != guid) {
      continue;
    }
    (samePairingHost ? sameHost : alternateHosts).add(service.address);
  }
  return [...sameHost, ...alternateHosts];
}

String? activeAdbConnectEndpoint(
  Set<String> activeRemotes,
  String guid,
  Iterable<String> candidates,
) =>
    activeRemotes
        .where((serial) => adbConnectGuidFromSerial(serial) == guid)
        .firstOrNull ??
    candidates.where(activeRemotes.contains).firstOrNull;

/// Stores only the GUID of a device paired by Mjolnir, not its expiring port or
/// pairing secret. A later discovery round can recover the connection even if
/// the QR dialog closed or the desktop app restarted before a port arrived.
class PairedWirelessReconnect {
  static const preferenceKey = 'pairedWirelessGuids';
  late final Future<SharedPreferences> _preferences = _load();
  final _guids = <String>{};
  final _foreground = <String>{};
  final _lastEndpoints = <String, String>{};
  final _retryAfter = <(String, String), DateTime>{};
  final _connected = ValueNotifier<Map<String, String>>(const {});
  bool _reconnecting = false;
  bool _disposed = false;

  ValueListenable<Map<String, String>> get connected => _connected;

  Future<void> initialize() async {
    await _preferences;
  }

  Set<String> get knownGuids => Set.unmodifiable(_guids);

  Future<List<MdnsService>> discoverForUserConnection(
    Future<List<MdnsService>> Function() discover,
  ) async {
    await _preferences;
    return discover();
  }

  Future<SharedPreferences> _load() async {
    final prefs = await SharedPreferences.getInstance();
    _guids.addAll(prefs.getStringList(preferenceKey) ?? const []);
    return prefs;
  }

  Future<T> finishPairing<T>(String guid, Future<T> Function() finish) async {
    _foreground.add(guid);
    try {
      final prefs = await _preferences;
      _retryAfter.removeWhere((key, _) => key.$1 == guid);
      if (_guids.add(guid)) {
        await prefs.setStringList(preferenceKey, _guids.toList());
      }
      return await finish();
    } finally {
      _foreground.remove(guid);
    }
  }

  void noteConnected(String guid, String endpoint) {
    if (_disposed || !_guids.contains(guid)) return;
    _lastEndpoints[guid] = endpoint;
    if (_connected.value[guid] != endpoint) {
      _connected.value = {..._connected.value, guid: endpoint};
    }
  }

  void _dropConnected(String guid) {
    if (_disposed || !_connected.value.containsKey(guid)) return;
    _connected.value = {..._connected.value}..remove(guid);
  }

  void noteDisconnected(String serial, String endpoint) {
    final nativeGuid = adbConnectGuidFromSerial(serial);
    final disconnected = _lastEndpoints.keys
        .where((guid) => guid == nativeGuid || _lastEndpoints[guid] == endpoint)
        .toList();
    for (final guid in disconnected) {
      _dropConnected(guid);
    }
  }

  Future<void> forgetGuids(Iterable<String> guids) async {
    final prefs = await _preferences;
    final removed = guids.where(_guids.contains).toSet();
    if (removed.isEmpty) return;
    for (final guid in removed) {
      _guids.remove(guid);
      _lastEndpoints.remove(guid);
      _retryAfter.removeWhere((key, _) => key.$1 == guid);
      _dropConnected(guid);
    }
    await prefs.setStringList(preferenceKey, _guids.toList());
  }

  Future<bool> reconnect({
    required Set<String> activeRemotes,
    Future<Set<String>> Function()? readActiveRemotes,
    required Future<List<MdnsService>> Function() discover,
    required Future<bool> Function(String endpoint) connect,
  }) async {
    if (_disposed || _reconnecting) return false;
    _reconnecting = true;
    var addedTransport = false;
    try {
      await _preferences;
      if (_disposed) return false;
      final waiting = <String>[];
      for (final guid in _guids) {
        if (_foreground.contains(guid)) continue;
        final active = activeAdbConnectEndpoint(activeRemotes, guid, [
          if (_lastEndpoints[guid] case final String last) last,
        ]);
        if (active == null) {
          _dropConnected(guid);
          waiting.add(guid);
        } else {
          noteConnected(guid, active);
        }
      }
      if (waiting.isEmpty) return false;
      final services = await discover();
      // Discovery is asynchronous: ADB may have auto-connected since the
      // caller's device snapshot, so recheck before opening any relay.
      final latest = await readActiveRemotes?.call() ?? activeRemotes;
      final now = DateTime.now();
      _retryAfter.removeWhere((_, time) => !now.isBefore(time));
      for (final guid in waiting) {
        bool canConnect() =>
            !_disposed && _guids.contains(guid) && !_foreground.contains(guid);
        if (!canConnect() || _connected.value.containsKey(guid)) continue;
        final candidates = adbConnectCandidates(services, guid: guid);
        final alreadyActive = activeAdbConnectEndpoint(latest, guid, [
          if (_lastEndpoints[guid] case final String last) last,
          ...candidates,
        ]);
        if (alreadyActive != null) {
          noteConnected(guid, alreadyActive);
          continue;
        }
        for (final address in candidates) {
          if (!canConnect()) break;
          if (_retryAfter.containsKey((guid, address))) continue;
          try {
            if (await connect(address)) {
              noteConnected(guid, address);
              addedTransport = true;
              break;
            }
          } catch (_) {
            // Stale advertisements must not block the next candidate.
          }
          if (canConnect()) {
            _retryAfter[(guid, address)] = DateTime.now().add(
              const Duration(seconds: 20),
            );
          }
        }
      }
      return addedTransport;
    } finally {
      _reconnecting = false;
    }
  }

  void dispose() {
    _disposed = true;
    _connected.dispose();
  }
}
