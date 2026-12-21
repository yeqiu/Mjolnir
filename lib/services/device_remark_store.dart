import 'package:shared_preferences/shared_preferences.dart';

import '../models/device.dart';

/// Local-only device labels, separate from Android's system device name.
class DeviceRemarkStore {
  static const _prefix = 'deviceRemark.';
  final _remarks = <String, String>{};
  late final Future<SharedPreferences> _preferences = _load();

  Future<SharedPreferences> _load() async {
    final prefs = await SharedPreferences.getInstance();
    for (final key in prefs.getKeys().where((key) => key.startsWith(_prefix))) {
      final value = prefs.getString(key)?.trim();
      if (value != null && value.isNotEmpty) _remarks[key] = value;
    }
    return prefs;
  }

  Future<void> load() async => await _preferences;

  String _key(Device device) => '$_prefix${device.remarkIdentity}';

  String? remarkFor(Device device) => _remarks[_key(device)];

  String listTitleFor(Device device) =>
      listTitleForIdentity(device.remarkIdentity, device.displayTitle);

  String listTitleForIdentity(String identity, String title) {
    final remark = _remarks['$_prefix$identity'];
    return remark == null ? title : '$remark($title)';
  }

  Future<void> save(Device device, String value) async {
    final prefs = await _preferences;
    final key = _key(device);
    final remark = value.trim();
    final saved = remark.isEmpty
        ? await prefs.remove(key)
        : await prefs.setString(key, remark);
    if (!saved) throw StateError('无法保存设备备注名');
    if (remark.isEmpty) {
      _remarks.remove(key);
    } else {
      _remarks[key] = remark;
    }
  }

  Future<void> migrateIdentity(String from, String to) async {
    if (from == to || from.isEmpty || to.isEmpty) return;
    final prefs = await _preferences;
    final fromKey = '$_prefix$from';
    final toKey = '$_prefix$to';
    final source = (_remarks[fromKey] ?? prefs.getString(fromKey))?.trim();
    if (source == null || source.isEmpty) return;
    final target = (_remarks[toKey] ?? prefs.getString(toKey))?.trim();
    if (target == null || target.isEmpty) {
      if (!await prefs.setString(toKey, source)) {
        throw StateError('无法迁移设备备注名');
      }
      _remarks[toKey] = source;
    }
    await prefs.remove(fromKey);
    _remarks.remove(fromKey);
  }
}
