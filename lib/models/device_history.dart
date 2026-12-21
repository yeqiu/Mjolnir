import 'device.dart';

/// A remembered transport and the last device identity observed for it.
class DeviceHistory {
  DeviceHistory(this.info);

  final Map<String, Map<String, String>> info;

  static String guidKey(String guid) => normalizeAdbMdnsName(guid);
  static String endpointKey(String endpoint) => 'endpoint:$endpoint';

  // The stock ADB pairing GUID is adb-<hardware serial>-<six random chars>.
  // Nonstandard GUIDs can still be associated via an observed ADB transport.
  static String? _guidSerial(String guid) =>
      RegExp(r'^adb-(.+)-[a-z0-9]{6}$').firstMatch(guidKey(guid))?.group(1);

  Map<String, Map<String, String>> updated({
    required List<Device> devices,
    required Set<String> guids,
    required Set<String> remembered,
    required Map<String, String> guidEndpoints,
    required Map<String, String> forwards,
  }) {
    final next = Map<String, Map<String, String>>.of(info);
    final live = devices.where((d) => d.state == 'device').toList();
    final transports = {
      for (final d in live)
        d: {d.serial, ...d.wirelessTransports, ?d.wirelessSerial},
    };
    bool hasTransport(Device d, String endpoint) => transports[d]!.any(
      (serial) => (forwards[serial] ?? serial) == endpoint,
    );

    void remember(String key, List<Device> matches) {
      if (matches.length != 1) return;
      final device = matches.single;
      final previous = next[key] ?? const <String, String>{};
      final identity = device.remarkIdentity;
      final keepPrevious =
          previous['identity'] == null || previous['identity'] == identity;
      next[key] = {
        'identity': identity,
        'name': device.deviceName ?? device.model,
        'model': device.model,
        'android': device.androidVersion?.isNotEmpty == true
            ? device.androidVersion!
            : keepPrevious
            ? previous['android'] ?? ''
            : '',
      };
    }

    for (final guid in guids) {
      final key = guidKey(guid);
      final serial = _guidSerial(key);
      final endpoint = guidEndpoints[guid];
      final connected = live
          .where(
            (d) =>
                transports[d]!.any(
                  (transport) => adbConnectGuidFromSerial(transport) == key,
                ) ||
                (endpoint != null && hasTransport(d, endpoint)),
          )
          .toList();
      remember(
        key,
        connected.isNotEmpty
            ? connected
            : live.where((d) {
                final identity = d.remarkIdentity.toLowerCase();
                return (serial != null && identity == 'hardware:$serial') ||
                    info[key]?['identity'] == d.remarkIdentity;
              }).toList(),
      );
    }

    for (final endpoint in remembered) {
      final key = endpointKey(endpoint);
      final direct = live.where((d) => hasTransport(d, endpoint)).toList();
      final previousIdentity = info[key]?['identity'];
      final known = live.where((d) => d.remarkIdentity == previousIdentity);
      // Migrate old IP-only entries once when exactly one connected device
      // reports that address. Never overwrite an established identity by IP.
      final host = endpointHost(endpoint);
      final byIp = live.where((d) => d.ip == host && !isLoopbackHost(host));
      remember(
        key,
        direct.isNotEmpty
            ? direct
            : (previousIdentity == null ? byIp : known).toList(),
      );
    }
    return next;
  }

  List<HistoryDevice> offline({
    required List<Device> devices,
    required Set<String> guids,
    required Set<String> remembered,
    required Map<String, String> guidEndpoints,
    required Map<String, String> legacyEndpoints,
    required Map<String, String> forwards,
  }) {
    String? groupingIdentity(String? identity, [String? guid]) {
      if (identity?.startsWith('hardware:') == true) {
        return identity!.toLowerCase();
      }
      final serial = guid == null ? null : _guidSerial(guid);
      return serial == null ? identity : 'hardware:$serial';
    }

    final active = devices.where((d) => d.state == 'device');
    final activeIds = active
        .map((d) => groupingIdentity(d.remarkIdentity))
        .toSet();
    final activeTransports = active
        .expand((d) => {d.serial, ...d.wirelessTransports, ?d.wirelessSerial})
        .map((s) => forwards[s] ?? s)
        .toSet();
    final activeGuids = active
        .expand((d) => {d.serial, ...d.wirelessTransports})
        .map(adbConnectGuidFromSerial)
        .nonNulls
        .toSet();
    final groups = <String, List<HistoryTransport>>{};
    void add(HistoryTransport transport, {String? identity}) {
      if (identity != null && activeIds.contains(identity)) return;
      if (activeTransports.contains(transport.endpoint) ||
          activeTransports.contains(transport.remembered)) {
        return;
      }
      groups.putIfAbsent(identity ?? transport.key, () => []).add(transport);
    }

    for (final guid in guids.toList()..sort()) {
      final key = guidKey(guid);
      if (activeGuids.contains(key)) continue;
      add(
        HistoryTransport(key: key, guid: guid, endpoint: guidEndpoints[guid]),
        identity: groupingIdentity(info[key]?['identity'], guid),
      );
    }
    for (final endpoint in remembered.toList()..sort()) {
      final key = endpointKey(endpoint);
      String? identity = groupingIdentity(info[key]?['identity']);
      final available = legacyEndpoints[endpoint];
      // A currently resolved mDNS address can associate an old endpoint with
      // its pairing entry, even before we've read metadata from the device.
      if (identity == null && available != null) {
        final matched = guidEndpoints.entries
            .where((e) => e.value == available)
            .toList();
        if (matched.length == 1) {
          final guid = matched.single.key;
          if (activeGuids.contains(guidKey(guid))) continue;
          identity =
              groupingIdentity(info[guidKey(guid)]?['identity'], guid) ??
              guidKey(guid);
        }
      }
      add(
        HistoryTransport(key: key, remembered: endpoint, endpoint: available),
        identity: identity,
      );
    }

    return groups.entries.map((entry) {
      final options = entry.value;
      final primary =
          options
              .where((t) => t.guid != null && t.endpoint != null)
              .firstOrNull ??
          options.where((t) => t.endpoint != null).firstOrNull ??
          options.where((t) => t.remembered != null).firstOrNull ??
          options.first;
      final metadata = [for (final option in options) ?info[option.key]];
      final best =
          metadata
              .where((m) => m['identity']?.startsWith('hardware:') == true)
              .firstOrNull ??
          metadata.firstOrNull;
      final name = best?['name'];
      final model = best?['model'];
      final label = model?.isNotEmpty == true
          ? Device.formatDisplayTitle(name, model!)
          : name ?? (options.any((t) => t.guid != null) ? '已配对设备' : '无线设备');
      final version = metadata
          .map((m) => m['android'])
          .whereType<String>()
          .where((v) => v.isNotEmpty)
          .firstOrNull;
      return HistoryDevice(
        label,
        version,
        best?['identity'] ?? entry.key,
        primary,
        List.unmodifiable(options),
      );
    }).toList();
  }
}

class HistoryTransport {
  const HistoryTransport({
    required this.key,
    this.guid,
    this.remembered,
    this.endpoint,
  });
  final String key;
  final String? guid;
  final String? remembered;
  final String? endpoint;
}

class HistoryDevice {
  const HistoryDevice(
    this.title,
    this.version,
    this.identity,
    this.transport,
    this.transports,
  );
  final String title;
  final String? version;
  final String identity;
  final HistoryTransport transport;
  final List<HistoryTransport> transports;
}
