import 'dart:io';

import 'package:flutter/services.dart';

import 'device_info_parser.dart';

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

Future<bool> setMacosClipboardFile(String path) async {
  if (!Platform.isMacOS) return false;
  try {
    return await _macos.invokeMethod<bool>('setClipboardFile', path) ?? false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}

Future<bool> quickLookMacosFile(String path) async {
  if (!Platform.isMacOS) return false;
  try {
    return await _macos.invokeMethod<bool>('quickLookFile', path) ?? false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
}
