class AdbDeviceEntry {
  const AdbDeviceEntry({
    required this.serial,
    required this.state,
    required this.description,
    required this.model,
  });
  final String serial;
  final String state;
  final String description;
  final String model;
}

class DeviceStats {
  const DeviceStats({
    required this.androidVersion,
    required this.batteryPercent,
    required this.usedBytes,
    required this.totalBytes,
    required this.deviceName,
  });
  final String androidVersion;
  final int? batteryPercent;
  final int? usedBytes;
  final int? totalBytes;
  final String? deviceName;

  String get storageLabel {
    if (usedBytes == null || totalBytes == null) return '';
    return '存储 ${(usedBytes! / 1073741824).toStringAsFixed(1)} / ${(totalBytes! / 1073741824).toStringAsFixed(1)} GiB';
  }
}

class MdnsService {
  const MdnsService(this.name, this.type, this.address);
  final String name;
  final String type;
  final String address;
  bool get isPairing => type.contains('_adb-tls-pairing._tcp');
}

List<AdbDeviceEntry> parseAdbDevices(String output) {
  final devices = <AdbDeviceEntry>[];
  // ADB's long device listing is space-aligned, but Bonjour may append a
  // literal " (2)" to an mDNS instance name. Preserve the entire serial.
  final row = RegExp(
    r'^(.+?\._adb-tls-connect\._tcp(?:\.local)?\.?|\S+)\s+(no permissions|\S+)(?:\s+(.*))?$',
    caseSensitive: false,
  );
  for (final line in output.split('\n')) {
    final text = line.trim();
    if (text.isEmpty ||
        text.startsWith('*') ||
        text == 'List of devices attached') {
      continue;
    }
    final match = row.firstMatch(text);
    if (match == null) continue;
    final description = match[3] ?? '';
    final model =
        RegExp(r'model:(\S+)')
            .firstMatch(description)
            ?.group(1)
            ?.replaceAll('_', ' ') ??
        'Android 设备';
    devices.add(
      AdbDeviceEntry(
        serial: match[1]!,
        state: match[2]!,
        description: description,
        model: model,
      ),
    );
  }
  return devices;
}

List<MdnsService> parseMdnsServices(String output) {
  final services = <MdnsService>[];
  final row = RegExp(
    r'^(.+?)\s+(_adb-tls-(?:connect|pairing)\._tcp\.?)(?:local\.?)?\s+(\S+)$',
  );
  for (final line in output.split('\n')) {
    final match = row.firstMatch(line.trim());
    if (match != null) {
      services.add(MdnsService(match[1]!, match[2]!, match[3]!));
    }
  }
  return services;
}

List<MdnsService> mergeAdbMdnsServices(
  Iterable<MdnsService> native,
  Iterable<MdnsService> adb,
) {
  final seen = <(String, bool, String)>{};
  return [
    for (final entry in [...native, ...adb])
      if (seen.add((entry.name.toLowerCase(), entry.isPairing, entry.address)))
        entry,
  ];
}

DeviceStats parseDeviceStats({
  required String androidVersion,
  required String batteryOutput,
  required String dfOutput,
  required String deviceNameOutput,
}) {
  final battery = int.tryParse(
    RegExp(r'level:\s*(\d+)').firstMatch(batteryOutput)?.group(1) ?? '',
  );
  int? used;
  int? total;
  final rows = dfOutput
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .toList();
  if (rows.isNotEmpty) {
    final columns = rows.last.split(RegExp(r'\s+'));
    if (columns.length >= 4) {
      total = int.tryParse(columns[1]);
      used = int.tryParse(columns[2]);
      if (total != null) total *= 1024;
      if (used != null) used *= 1024;
    }
  }
  final name = deviceNameOutput.trim();
  return DeviceStats(
    androidVersion: androidVersion.trim(),
    batteryPercent: battery,
    usedBytes: used,
    totalBytes: total,
    deviceName: name.isEmpty || name == 'null' ? null : name,
  );
}

String? parseWlanIp(String output) {
  String? interfaceName;
  for (final line in output.split('\n')) {
    final interfaceMatch = RegExp(r'^\d+:\s+([^:@]+)').firstMatch(line);
    if (interfaceMatch != null) {
      interfaceName = interfaceMatch.group(1);
      if (interfaceName!.startsWith('wlan')) {
        final inlineIpv4 = RegExp(r'\binet\s+(\d+\.\d+\.\d+\.\d+)/')
            .firstMatch(line);
        if (inlineIpv4 != null) return inlineIpv4.group(1);
      }
      continue;
    }
    if (interfaceName != null && interfaceName.startsWith('wlan')) {
      final ipv4 = RegExp(r'\binet\s+(\d+\.\d+\.\d+\.\d+)/').firstMatch(line);
      if (ipv4 != null) return ipv4.group(1);
    }
  }
  return null;
}
