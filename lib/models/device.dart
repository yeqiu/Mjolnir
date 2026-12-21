class Device {
  Device(this.serial, this.state, this.description, this.model);
  final String serial;
  final String state;
  final String description;
  final String model;
  String? details;
  String? androidVersion;
  String? storageText;
  String? deviceName;
  String? ip;
  String? hardwareSerial;
  int? battery;
  bool wirelessConnected = false;
  String? wirelessSerial;
  String? wirelessEndpoint;
  // All ADB wireless transports represented by this one device card.
  final wirelessTransports = <String>{};

  String get displayTitle => formatDisplayTitle(deviceName, model);

  static String formatDisplayTitle(String? name, String model) =>
      name == null || name.isEmpty || name == model ? model : '$name · $model';

  /// Prefer the phone's physical serial, which is independent of USB, IP,
  /// wireless pairing ports and Bonjour transport aliases.
  String get remarkIdentity {
    final hardware = _hardwareIdentity(this);
    if (hardware != null) return 'hardware:$hardware';
    if (!isAdbWirelessSerial(serial)) return 'hardware:$serial';
    final guid =
        adbConnectGuidFromSerial(serial) ??
        wirelessTransports.map(adbConnectGuidFromSerial).nonNulls.firstOrNull;
    return guid == null ? 'transport:$serial' : 'bonjour:$guid';
  }

  String get transportLabel {
    if (state != 'device') return state;
    if (wirelessConnected) return 'USB 已连接 · 无线已连接';
    if (isAdbWirelessSerial(serial)) return '无线连接';
    return 'USB 已连接';
  }
}

final _adbConnectSuffix = RegExp(
  r'\._adb-tls-connect\._tcp(?:\.local)?\.?$',
  caseSensitive: false,
);

String? adbMdnsConnectInstance(String serial) {
  final match = _adbConnectSuffix.firstMatch(serial);
  return match == null ? null : serial.substring(0, match.start);
}

final _collisionSuffix = RegExp(r' \(\d+\)$');

String _mdnsInstanceName(String value) => value
    .trim()
    .toLowerCase()
    .replaceFirst(RegExp(r'\.$'), '')
    .replaceFirst(RegExp(r'\.local$'), '')
    .replaceFirst(_collisionSuffix, '');

bool _hasLiteralQuotes(String value) =>
    value.length >= 2 && value.startsWith('"') && value.endsWith('"');

bool adbMdnsNameHasQuotes(String value) =>
    _hasLiteralQuotes(_mdnsInstanceName(value));

String normalizeAdbMdnsName(String value) {
  final name = _mdnsInstanceName(value);
  return _hasLiteralQuotes(name)
      ? name.substring(1, name.length - 1).replaceFirst(_collisionSuffix, '')
      : name;
}

String? adbConnectGuidFromSerial(String serial) {
  final name = adbMdnsConnectInstance(serial);
  return name == null ? null : normalizeAdbMdnsName(name);
}

bool isAdbWirelessSerial(String serial) =>
    serial.contains(':') || adbMdnsConnectInstance(serial) != null;

String endpointHost(String endpoint) {
  final separator = endpoint.lastIndexOf(':');
  if (separator <= 0) return endpoint;
  return endpoint
      .substring(0, separator)
      .replaceAll('[', '')
      .replaceAll(']', '');
}

bool isLoopbackHost(String host) =>
    host == '127.0.0.1' || host == '::1' || host == 'localhost';

/// Before querying stats, group Bonjour aliases without changing the actual
/// ADB serial used to address each transport.
List<List<Device>> groupMdnsTransports(Iterable<Device> devices) {
  final groups = <(bool, String), List<Device>>{};
  for (final device in devices) {
    final guid = adbConnectGuidFromSerial(device.serial);
    groups
        .putIfAbsent((guid != null, guid ?? device.serial), () => [])
        .add(device);
  }
  return groups.values.toList();
}

int _transportRank(Device device, Map<String, String> forwardHosts) {
  final instance = adbMdnsConnectInstance(device.serial);
  return (device.state == 'device' ? 16 : 0) +
      (device.androidVersion?.isNotEmpty == true ? 8 : 0) +
      (forwardHosts.containsKey(device.serial) ? 4 : 0) +
      (instance != null &&
              instance.toLowerCase() == normalizeAdbMdnsName(instance)
          ? 2
          : 0);
}

int compareDeviceTransports(Device a, Device b, Map<String, String> forwards) {
  final rank = _transportRank(
    b,
    forwards,
  ).compareTo(_transportRank(a, forwards));
  return rank != 0 ? rank : a.serial.compareTo(b.serial);
}

Device _selectTransport(List<Device> group, Map<String, String> forwards) {
  group.sort((a, b) => compareDeviceTransports(a, b, forwards));
  final preferred = group.first;
  for (final member in group) {
    if (isAdbWirelessSerial(member.serial)) {
      preferred.wirelessTransports.add(member.serial);
      preferred.wirelessTransports.addAll(member.wirelessTransports);
    }
  }
  return preferred;
}

String? _hardwareIdentity(Device device) {
  final serial = device.hardwareSerial?.trim();
  if (serial == null ||
      serial.isEmpty ||
      const {'unknown', 'null'}.contains(serial.toLowerCase())) {
    return null;
  }
  return serial;
}

List<Device> mergeDuplicateDevices(
  List<Device> input,
  Map<String, String> forwardHosts,
) {
  final visible = input.where(
    (device) =>
        device.state != 'offline' &&
        !(isAdbWirelessSerial(device.serial) &&
            device.state != 'device' &&
            isLoopbackHost(endpointHost(device.serial)) &&
            !forwardHosts.containsKey(device.serial)),
  );
  // First collapse native mDNS aliases, even if only one could return stats.
  final unique = groupMdnsTransports(visible)
      .map((group) => _selectTransport(group, forwardHosts))
      .toList();
  final usbByIp = <String, Device>{};
  final usbByHardwareSerial = <String, Device>{};
  for (final device in unique) {
    if (isAdbWirelessSerial(device.serial) || device.state != 'device') {
      continue;
    }
    if (device.ip != null) usbByIp.putIfAbsent(device.ip!, () => device);
    final hardware = _hardwareIdentity(device);
    if (hardware != null) {
      usbByHardwareSerial.putIfAbsent(hardware, () => device);
    }
  }
  // Native ADB and a local relay can also coexist. A verified hardware serial
  // identifies the phone even when the two transports have different names.
  final wirelessByHardware = <String, List<Device>>{};
  for (final device in unique) {
    final hardware = _hardwareIdentity(device);
    if (isAdbWirelessSerial(device.serial) && hardware != null) {
      wirelessByHardware.putIfAbsent(hardware, () => []).add(device);
    }
  }
  final merged = <Device>[];
  final handled = <String>{};
  for (var device in unique) {
    if (isAdbWirelessSerial(device.serial)) {
      final hardware = _hardwareIdentity(device);
      if (hardware != null) {
        if (!handled.add(hardware)) continue;
        device = _selectTransport(wirelessByHardware[hardware]!, forwardHosts);
      }
      final remote = forwardHosts[device.serial] ?? device.serial;
      final usb =
          usbByIp[endpointHost(remote)] ?? usbByHardwareSerial[hardware];
      if (usb != null) {
        if (device.state == 'device') {
          usb.wirelessTransports.addAll(device.wirelessTransports);
          final isOwnedForward = forwardHosts.containsKey(device.serial);
          final existingIsOwned =
              usb.wirelessSerial != null &&
              forwardHosts.containsKey(usb.wirelessSerial);
          if (!usb.wirelessConnected || (isOwnedForward && !existingIsOwned)) {
            usb.wirelessConnected = true;
            usb.wirelessSerial = device.serial;
            usb.wirelessEndpoint = remote;
          }
        }
        continue;
      }
    }
    merged.add(device);
  }
  return merged;
}
