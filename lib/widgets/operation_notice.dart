import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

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
      action: directory != null && Platform.isMacOS
          ? SnackBarAction(
              label: '打开所在目录',
              onPressed: () {
                unawaited(() async {
                  try {
                    final result = await Process.run('/usr/bin/open', [
                      directory,
                    ]);
                    if (result.exitCode != 0) throw StateError(result.stderr);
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
