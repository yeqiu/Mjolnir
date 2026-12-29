import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../services/adb_quick_actions.dart';
import '../services/macos_bridge.dart';

/// A non-modal result message shared by the device detail tools.
void showOperationNotice(
  BuildContext context,
  String message, {
  String? directory,
}) {
  if (!context.mounted) return;
  final messenger = ScaffoldMessenger.of(context);
  messenger.clearSnackBars();
  messenger.removeCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      duration: const Duration(seconds: 5),
      content: Text(message, maxLines: 4, overflow: TextOverflow.ellipsis),
      action: directory != null && (Platform.isMacOS || Platform.isWindows)
          ? SnackBarAction(
              label: '打开所在目录',
              onPressed: () {
                unawaited(() async {
                  try {
                    await openDesktopTarget(directory);
                  } catch (error) {
                    if (context.mounted) {
                      showOperationNotice(context, '打开目录失败：$error');
                    }
                  }
                }());
              },
            )
          : null,
    ),
  );
}

void showApkExportNotice(BuildContext context, ApkExportResult result) {
  final title = result.isSplit
      ? '分包 APK ZIP 已导出（${result.apkNames.length} 个 APK；ZIP 仅用于备份或分享，不支持拖入安装）'
      : 'APK 已导出';
  showOperationNotice(
    context,
    '$title：${result.file.path}',
    directory: result.file.parent.path,
  );
}
