import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crop_your_image/crop_your_image.dart';
import 'package:material_ui/material_ui.dart';

/// Limits the editor's working resolution, and decodes the first frame of an
/// animated image so preview and saved icon always agree.
Future<Uint8List> loadDeviceIconSource(String path) async {
  const maxBytes = 32 * 1024 * 1024;
  if (await FileSystemEntity.type(path) != FileSystemEntityType.file) {
    throw const FormatException('请选择一张图片文件');
  }
  final file = await File(path).open();
  final Uint8List bytes;
  try {
    final length = await file.length();
    if (length > maxBytes) throw const FormatException('图片不得超过 32 MB');
    if (length == 0) throw const FormatException('图片文件为空');
    bytes = await file.read(length);
  } finally {
    await file.close();
  }
  return _resizePng(bytes, maxSide: 1536, source: true);
}

Future<Uint8List> _resizePng(
  Uint8List bytes, {
  required int maxSide,
  bool source = false,
}) async {
  final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final width = descriptor.width;
    final height = descriptor.height;
    if (source && width * height > 64000000) {
      throw const FormatException('图片像素过多，请先缩小原图');
    }
    final scale = math.min(1.0, maxSide / math.max(width, height));
    final targetWidth = (width * scale).round();
    final targetHeight = (height * scale).round();
    if (source && math.min(targetWidth, targetHeight) < 16) {
      throw const FormatException('图片太小或长宽比例过大，无法裁剪图标');
    }
    codec = await descriptor.instantiateCodec(
      targetWidth: targetWidth,
      targetHeight: targetHeight,
    );
    image = (await codec.getNextFrame()).image;
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    if (png == null) throw const FormatException('无法生成图标');
    return png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
  } on FormatException {
    rethrow;
  } catch (_) {
    throw const FormatException('无法读取图片，请选择受支持且未损坏的图片');
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer.dispose();
  }
}

Future<Uint8List?> showDeviceIconCropDialog(
  BuildContext context,
  Uint8List image,
) => showDialog<Uint8List>(
  context: context,
  barrierDismissible: false,
  builder: (_) => _DeviceIconCropDialog(image: image),
);

class _DeviceIconCropDialog extends StatefulWidget {
  const _DeviceIconCropDialog({required this.image});

  final Uint8List image;

  @override
  State<_DeviceIconCropDialog> createState() => _DeviceIconCropDialogState();
}

class _DeviceIconCropDialogState extends State<_DeviceIconCropDialog> {
  final _controller = CropController();
  bool _ready = false;
  bool _saving = false;
  String? _error;

  Future<void> _onCropped(CropResult result) async {
    if (!mounted) return;
    try {
      final cropped = switch (result) {
        CropSuccess(:final croppedImage) => croppedImage,
        CropFailure() => throw const FormatException('请重新调整裁剪区域'),
      };
      final icon = await _resizePng(cropped, maxSide: 256);
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        Navigator.of(context).pop(icon);
      }
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = '裁剪失败，请调整图片后重试。';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AlertDialog(
      title: const Text('裁剪手机图标'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: AspectRatio(
                aspectRatio: 1,
                child: Crop(
                  image: widget.image,
                  controller: _controller,
                  withCircleUi: true,
                  interactive: true,
                  fixCropRect: true,
                  initialRectBuilder: InitialRectBuilder.withBuilder((
                    viewport,
                    _,
                  ) {
                    final diameter = viewport.shortestSide * .85;
                    return Rect.fromCenter(
                      center: viewport.center,
                      width: diameter,
                      height: diameter,
                    );
                  }),
                  baseColor: colors.surfaceContainerHighest,
                  maskColor: colors.scrim.withValues(alpha: .65),
                  progressIndicator: const CircularProgressIndicator(),
                  onStatusChanged: (status) {
                    final ready = status == CropStatus.ready;
                    if (mounted && _ready != ready) {
                      setState(() => _ready = ready);
                    }
                  },
                  onCropped: _onCropped,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              _error ?? '拖动图片调整位置，使用滚轮或触控板缩放。',
              style: TextStyle(color: _error == null ? null : colors.error),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: !_ready || _saving
              ? null
              : () {
                  setState(() {
                    _saving = true;
                    _error = null;
                  });
                  _controller.cropCircle();
                },
          child: Text(_saving ? '裁剪中…' : '确认更换'),
        ),
      ],
    );
  }
}
