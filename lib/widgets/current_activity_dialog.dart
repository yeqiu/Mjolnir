import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../services/adb_quick_actions.dart';

class CurrentActivityDialog extends StatefulWidget {
  const CurrentActivityDialog({super.key, required this.info});

  final CurrentActivityInfo info;

  @override
  State<CurrentActivityDialog> createState() => _CurrentActivityDialogState();
}

class _CurrentActivityDialogState extends State<CurrentActivityDialog> {
  String? _copied;

  Widget _copyField(String label, String value, {required Widget content}) {
    final copied = _copied == label;
    return Tooltip(
      message: copied ? '已复制$label' : '复制$label',
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: () async {
          await Clipboard.setData(ClipboardData(text: value));
          if (mounted) setState(() => _copied = label);
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5, horizontal: 4),
          child: Row(
            children: [
              Expanded(child: content),
              const SizedBox(width: 8),
              Icon(
                copied ? Icons.check : Icons.content_copy_outlined,
                size: 16,
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.info;
    final theme = Theme.of(context);
    const fallback = CircleAvatar(radius: 24, child: Icon(Icons.apps));
    return AlertDialog(
      title: const Text('当前 Activity'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  if (info.iconBytes == null)
                    fallback
                  else
                    Image.memory(
                      info.iconBytes!,
                      width: 48,
                      height: 48,
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => fallback,
                    ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      children: [
                        if (info.appName case final String name)
                          _copyField(
                            '应用名',
                            name,
                            content: Text(
                              name,
                              style: theme.textTheme.titleMedium,
                            ),
                          ),
                        _copyField(
                          '包名',
                          info.packageName,
                          content: Text(
                            info.packageName,
                            style: theme.textTheme.bodyMedium,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _copyField(
                'Activity',
                info.activityName,
                content: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Activity', style: theme.textTheme.titleSmall),
                    const SizedBox(height: 2),
                    Text(info.activityName, style: theme.textTheme.bodyMedium),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}
