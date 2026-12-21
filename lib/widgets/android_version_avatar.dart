import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

/// Uses the official platform badge (or release wordmark) when bundled.
class AndroidVersionAvatar extends StatelessWidget {
  const AndroidVersionAvatar({
    super.key,
    this.version,
    this.radius = 28,
    this.customIcon,
  });

  final String? version;
  final double radius;
  final Uint8List? customIcon;

  int? get _major => int.tryParse(
    RegExp(r'^\s*(\d+)').firstMatch(version ?? '')?.group(1) ?? '',
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox.square(
      dimension: radius * 2,
      child: ClipOval(
        child: ColoredBox(
          color: colors.surfaceContainerHighest,
          child: customIcon == null
              ? _defaultIcon(colors)
              : Image.memory(
                  customIcon!,
                  fit: BoxFit.cover,
                  semanticLabel: '自定义手机图标',
                  errorBuilder: (_, _, _) => _defaultIcon(colors),
                ),
        ),
      ),
    );
  }

  Widget _defaultIcon(ColorScheme colors) {
    final major = _major;
    if (major != null && major >= 10 && major <= 17) {
      final wordmark = major <= 12;
      return Padding(
        // Older releases use wide wordmarks; inset them so the text stays legible.
        padding: EdgeInsets.all(wordmark ? radius * .23 : radius * .06),
        child: Image.asset(
          'assets/android_versions/$major.png',
          fit: BoxFit.contain,
          color: wordmark ? colors.onSurface : null,
          semanticLabel: 'Android $major',
        ),
      );
    }
    return Center(
      child: major == null
          ? Icon(Icons.devices, color: colors.onSurface)
          : Text(
              'Android\n$major',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: radius * .38, color: colors.onSurface),
            ),
    );
  }
}
