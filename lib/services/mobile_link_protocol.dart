import 'dart:convert';
import 'dart:math';

import 'adb_media_service.dart';

// This port is reserved on the phone; adb reverse maps it to a random
// loopback listener on the connected computer. No LAN listener is needed.
const mobileLinkPort = 43862;
const mobileLinkPackage = 'com.yeqiu.mjolnir';
const mobileLinkVersion = 1;

String newMobileLinkToken() {
  final random = Random.secure();
  return base64Url
      .encode(List.generate(32, (_) => random.nextInt(256)))
      .replaceAll('=', '');
}

Map<String, Object?> mobileMediaJson(AdbMediaItem item) => {
  'id': item.id,
  'name': item.displayName,
  'mime': item.mimeType,
  'type': item.type.name,
  'size': item.sizeBytes,
  'date': item.dateAddedSeconds,
  'duration': item.durationMs,
};

// Never accept a raw URI, command or desktop path from the mobile client.
// IDs are MediaStore numeric IDs and the URI is reconstructed by AdbMediaItem.
AdbMediaItem mobileMediaFromJson(Object? raw) {
  if (raw is! Map) throw const FormatException('无效的媒体项目');
  final id = raw['id'];
  final name = raw['name'];
  final mime = raw['mime'];
  final type = raw['type'];
  final size = raw['size'];
  final date = raw['date'];
  final duration = raw['duration'];
  if (id is! String ||
      !RegExp(r'^\d{1,19}$').hasMatch(id) ||
      name is! String ||
      name.length > 255 ||
      name.trim().isEmpty ||
      mime is! String ||
      mime.length > 128 ||
      (type != 'image' && type != 'video') ||
      !mime.startsWith('$type/') ||
      size is! int ||
      size < 0 ||
      date is! int ||
      date < 0 ||
      (duration != null && (duration is! int || duration < 0))) {
    throw const FormatException('无效的媒体信息');
  }
  return AdbMediaItem(
    id: id,
    displayName: name,
    mimeType: mime,
    type: type == 'image' ? AdbMediaType.image : AdbMediaType.video,
    sizeBytes: size,
    dateAddedSeconds: date,
    durationMs: duration as int?,
  );
}

class MobileTransferProgress {
  const MobileTransferProgress({
    required this.id,
    required this.total,
    required this.completed,
    required this.succeeded,
    required this.failed,
    this.currentName,
    this.receivedBytes = 0,
    this.totalBytes,
    this.errors = const [],
    required this.finished,
  });

  final String id;
  final int total, completed, succeeded, failed, receivedBytes;
  final String? currentName;
  final int? totalBytes;
  final List<String> errors;
  final bool finished;

  double get fraction {
    if (total == 0) return 0;
    final bytes = totalBytes;
    final partial = bytes == null || bytes <= 0
        ? 0.0
        : (receivedBytes / bytes).clamp(0.0, 1.0);
    return ((completed + partial) / total).clamp(0.0, 1.0);
  }

  String get resultText => failed == 0
      ? '传输成功，已发送 $succeeded 项到电脑'
      : succeeded == 0
      ? '传输失败，共 $failed 项未发送'
      : '传输完成，成功 $succeeded 项，失败 $failed 项';

  Map<String, Object?> toJson() => {
    'id': id,
    'total': total,
    'completed': completed,
    'succeeded': succeeded,
    'failed': failed,
    'currentName': currentName,
    'receivedBytes': receivedBytes,
    'totalBytes': totalBytes,
    'errors': errors,
    'finished': finished,
  };

  factory MobileTransferProgress.fromJson(Map<String, dynamic> json) =>
      MobileTransferProgress(
        id: json['id'] as String,
        total: json['total'] as int,
        completed: json['completed'] as int,
        succeeded: json['succeeded'] as int,
        failed: json['failed'] as int,
        currentName: json['currentName'] as String?,
        receivedBytes: json['receivedBytes'] as int,
        totalBytes: json['totalBytes'] as int?,
        errors: List<String>.from(json['errors'] as List),
        finished: json['finished'] as bool,
      );
}

class MobileConnectionInfo {
  const MobileConnectionInfo({
    required this.computerName,
    required this.platform,
    required this.usb,
    required this.wireless,
    this.transfer,
  });
  final String computerName, platform;
  final bool usb, wireless;
  final MobileTransferProgress? transfer;

  String get label => usb && wireless
      ? 'USB 和无线已连接'
      : wireless
      ? '无线已连接'
      : 'USB 已连接';

  factory MobileConnectionInfo.fromJson(Map<String, dynamic> json) {
    if (json['version'] != mobileLinkVersion) {
      throw const FormatException('电脑端版本不兼容');
    }
    return MobileConnectionInfo(
      computerName: json['computerName'] as String,
      platform: json['platform'] as String,
      usb: json['usb'] as bool,
      wireless: json['wireless'] as bool,
      transfer: json['transfer'] == null
          ? null
          : MobileTransferProgress.fromJson(
              Map<String, dynamic>.from(json['transfer'] as Map),
            ),
    );
  }
}
