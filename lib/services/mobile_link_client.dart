import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'adb_media_service.dart';
import 'mobile_link_protocol.dart';

class MobilePlatform {
  static const channel = MethodChannel('com.yeqiu.mjolnir/service');
  Future<String?> linkToken() => channel.invokeMethod<String>('getLinkToken');
  Future<void> openDeveloperSettings() =>
      channel.invokeMethod<void>('openDeveloperSettings');
  Future<void> toast(String message) =>
      channel.invokeMethod<void>('toast', {'message': message});
  bool _requestingMediaPermission = false;
  bool get requestingMediaPermission => _requestingMediaPermission;
  Future<String> requestMediaPermission() async {
    _requestingMediaPermission = true;
    try {
      return await channel.invokeMethod<String>('requestMediaPermission') ??
          'denied';
    } finally {
      _requestingMediaPermission = false;
    }
  }

  Future<List<AdbMediaItem>> listMedia() async {
    final raw = await channel.invokeListMethod<Object?>('listMedia') ?? [];
    return sortAdbMediaByNewest(raw.map(mobileMediaFromJson).toList());
  }

  Future<Uint8List?> thumbnail(AdbMediaItem item) async {
    try {
      return await channel.invokeMethod<Uint8List>('mediaThumbnail', {
        'id': item.id,
        'type': item.type.name,
      });
    } catch (_) {
      return null;
    }
  }
}

class MobileLinkClient {
  MobileLinkClient(this.platform);
  final MobilePlatform platform;
  Future<Map<String, dynamic>> _request(
    String method,
    String path, [
    Map<String, Object?>? body,
  ]) async {
    final token = await platform.linkToken();
    if (token == null) throw StateError('尚未连接电脑');
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 2)
      ..findProxy = ((_) => 'DIRECT');
    try {
      final request = await client
          .openUrl(method, Uri.http('127.0.0.1:$mobileLinkPort', path))
          .timeout(const Duration(seconds: 3));
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      }
      final response = await request.close().timeout(
        const Duration(seconds: 4),
      );
      final json = jsonDecode(
        await response
            .transform(utf8.decoder)
            .join()
            .timeout(const Duration(seconds: 4)),
      ) as Map<String, dynamic>;
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError(json['error'] ?? '电脑端操作失败');
      }
      return json;
    } finally {
      client.close(force: true);
    }
  }

  Future<MobileConnectionInfo?> status() async {
    try {
      return MobileConnectionInfo.fromJson(await _request('GET', '/status'));
    } catch (_) {
      return null;
    }
  }

  Future<MobileTransferProgress> transfer(
    String id,
    List<AdbMediaItem> items,
  ) async => MobileTransferProgress.fromJson(
    await _request('POST', '/transfer', {
      'id': id,
      'items': items.map(mobileMediaJson).toList(),
    }),
  );
  Future<void> disconnect() async {
    await _request('POST', '/disconnect');
  }
}
