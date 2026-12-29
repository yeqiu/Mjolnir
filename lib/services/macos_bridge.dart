import 'dart:io';

import 'package:flutter/services.dart';

import 'device_info_parser.dart';

const _windows = MethodChannel('mjolnir/windows');
const _macos = MethodChannel('mjolnir/macos');

enum ScrcpyWindowActivation {
  activated,
  inactive,
  exited,
  timeout,
  unavailable,
}

Future<List<MdnsService>> macosBonjourServices() async {
  if (!Platform.isMacOS) return [];
  try {
    final entries = await _macos.invokeListMethod<Map<Object?, Object?>>(
      'adbBonjourServices',
    );
    return [
      for (final entry in entries ?? const <Map<Object?, Object?>>[])
        if (entry['name'] case final String name)
          if (entry['type'] case final String type)
            if (entry['address'] case final String address)
              MdnsService(name, type, address),
    ];
  } on MissingPluginException {
    return [];
  } on PlatformException {
    return [];
  }
}

Future<ScrcpyWindowActivation> activateScrcpyWindow(int pid) async {
  if (!Platform.isMacOS) return ScrcpyWindowActivation.unavailable;
  try {
    final value = await _macos.invokeMethod<Object?>('activateScrcpy', pid);
    return switch (value) {
      'activated' || true => ScrcpyWindowActivation.activated,
      'inactive' => ScrcpyWindowActivation.inactive,
      'exited' => ScrcpyWindowActivation.exited,
      'timeout' => ScrcpyWindowActivation.timeout,
      _ => ScrcpyWindowActivation.unavailable,
    };
  } on MissingPluginException {
    // Unit tests and non-desktop runners may not have the host bridge.
    return ScrcpyWindowActivation.unavailable;
  } on PlatformException {
    // Failure to give the window focus must not stop an otherwise live mirror.
    return ScrcpyWindowActivation.unavailable;
  }
}

Future<bool> setMacosClipboardImage(Uint8List bytes) async {
  if (!Platform.isMacOS) return false;
  try {
    return await _macos.invokeMethod<bool>('setClipboardImage', bytes) ?? false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}

Future<bool> setDesktopClipboardFile(String path) =>
    _desktopAction('setClipboardFile', path);

Future<bool> previewDesktopFile(String path) =>
    _desktopAction(Platform.isWindows ? 'previewFile' : 'quickLookFile', path);

Future<bool> _desktopAction(String method, String path) async {
  if (!Platform.isMacOS && !Platform.isWindows) return false;
  final channel = Platform.isWindows ? _windows : _macos;
  try {
    return await channel.invokeMethod<bool>(method, path) ?? false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}

Future<void> openDesktopTarget(String target) async {
  if (Platform.isWindows) {
    if (!await _desktopAction('openTarget', target)) {
      throw StateError('无法打开：$target');
    }
    return;
  }
  final result = await Process.run('/usr/bin/open', [
    target,
  ]).timeout(const Duration(seconds: 10));
  if (result.exitCode != 0) throw StateError(result.stderr);
}
