import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:crop_your_image/crop_your_image.dart';
import 'package:cross_file/cross_file.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mjolnir/models/device.dart';
import 'package:mjolnir/pages/device_detail_page.dart';
import 'package:mjolnir/services/app_route_tracker.dart';
import 'package:mjolnir/services/device_icon_store.dart';
import 'package:mjolnir/services/mjolnir_workspace.dart';
import 'package:mjolnir/widgets/android_version_avatar.dart';
import 'package:mjolnir/widgets/device_icon_crop_dialog.dart';

final class _TestPlatformFile extends PlatformFile {
  _TestPlatformFile(this._path);
  final String _path;
  @override
  String get name => 'phone.png';
  @override
  Uri get uri => Uri.file(_path);
  @override
  XFile get xFile => XFile(_path);
  @override
  int? lengthSync() => File(_path).lengthSync();
  @override
  Future<int?> length() async => File(_path).length();
  @override
  Future<Uint8List> readAsBytes() => File(_path).readAsBytes();
  @override
  Stream<Uint8List> readAsByteStream() =>
      File(_path).openRead().map(Uint8List.fromList);
}

class _ImagePicker extends FilePickerPlatform {
  String? path;
  int calls = 0;

  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    expect(type, FileType.custom);
    expect(allowedExtensions, contains('png'));
    calls++;
    final selected = path;
    return selected == null ? null : _TestPlatformFile(selected);
  }
}

void main() {
  test('icons persist and are shared by the same physical device', () async {
    final directory = Directory.systemTemp.createTempSync('mjolnir-icon-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final usb = Device('same-phone', 'device', '', 'phone');
    final wifi = Device('192.168.1.8:5555', 'device', '', 'phone')
      ..hardwareSerial = 'same-phone';
    final other = Device('other', 'device', '', 'phone');
    final bytes = File('assets/android_versions/15.png').readAsBytesSync();
    final store = DeviceIconStore(directory: directory);
    await store.load();
    expect(store.iconForIdentity(usb.remarkIdentity), isNull);
    await store.save(usb.remarkIdentity, bytes);
    expect(store.iconForIdentity(wifi.remarkIdentity), bytes);
    expect(store.iconForIdentity(other.remarkIdentity), isNull);
    final newBytes = File('assets/android_versions/16.png').readAsBytesSync();
    await store.save(wifi.remarkIdentity, newBytes);
    final reopened = DeviceIconStore(directory: directory);
    await reopened.load();
    expect(reopened.iconForIdentity(usb.remarkIdentity), newBytes);
    expect(directory.listSync(), hasLength(1));
  });

  testWidgets('both default and custom avatars are circular', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Center(child: AndroidVersionAvatar(version: '11')),
      ),
    );
    expect(find.byType(ClipOval), findsOneWidget);
    expect(tester.getSize(find.byType(ClipOval)), const Size(56, 56));
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: AndroidVersionAvatar(
            customIcon: File('assets/android_versions/15.png')
                .readAsBytesSync(),
          ),
        ),
      ),
    );
    expect(find.byType(ClipOval), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Image && widget.image is MemoryImage,
      ),
      findsOneWidget,
    );
  });

  test('source validation rejects invalid images', () async {
    final directory = Directory.systemTemp.createTempSync('mjolnir-bad-icon-');
    addTearDown(() => directory.deleteSync(recursive: true));
    final invalid = File('${directory.path}/broken.png')
      ..writeAsStringSync('not an image');
    await expectLater(
      loadDeviceIconSource(invalid.path),
      throwsFormatException,
    );
    await expectLater(
      loadDeviceIconSource(directory.path),
      throwsFormatException,
    );
  });

  testWidgets(
    'picker and desktop drop share a circular crop flow; cancel does not save',
    (tester) async {
      final temp = Directory.systemTemp.createTempSync('mjolnir-icon-widget-');
      addTearDown(() => temp.deleteSync(recursive: true));
      final workspace = (await tester.runAsync(
        () => MjolnirWorkspace.create(temp),
      ))!;
      final imagePath = File('assets/android_versions/15.png').absolute.path;
      final previousPicker = FilePickerPlatform.instance;
      final picker = _ImagePicker()..path = imagePath;
      FilePickerPlatform.instance = picker;
      addTearDown(() => FilePickerPlatform.instance = previousPicker);
      final avatar = find.byKey(const Key('device-avatar'));
      final drop = find.byKey(const Key('device-icon-drop-target'));
      Uint8List? saved;
      await tester.pumpWidget(
        MaterialApp(
          home: DeviceDetailPage(
            device: Device('test', 'device', '', 'test phone'),
            adbPath: 'unused',
            workspace: workspace,
            onSaveRemark: (_) async {},
            onSaveIcon: (value) async => saved = value,
          ),
        ),
      );
      await tester.pumpAndSettle();

      Future<void> waitFor(Finder finder, [bool Function()? ready]) async {
        for (var i = 0; i < 200; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 20));
          if (finder.evaluate().isNotEmpty && (ready == null || ready())) {
            return;
          }
        }
        fail('Timed out waiting for $finder');
      }

      await tester.tap(
        avatar,
        buttons: kSecondaryMouseButton,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text('修改图标'));
        // Give file reading and decoding time to begin outside the fake clock.
        await tester.pump(const Duration(milliseconds: 400));
      });
      await waitFor(find.byType(Crop));
      expect(picker.calls, 1);
      final crop = tester.widget<Crop>(find.byType(Crop));
      expect(crop.withCircleUi, isTrue);
      expect(crop.interactive, isTrue);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(saved, isNull);

      await tester.runAsync(() async {
        final target = tester.widget<DropTarget>(drop);
        target.onDragDone!(
          DropDoneDetails(
            files: [DropItemFile(imagePath)],
            localPosition: Offset.zero,
            globalPosition: Offset.zero,
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await waitFor(find.text('确认更换'), () {
        final button = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, '确认更换'),
        );
        return button.onPressed != null;
      });
      await tester.runAsync(() async {
        await tester.tap(find.text('确认更换'));
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await waitFor(find.text('手机图标已更新'));
      expect(picker.calls, 1);
      expect(saved, isNotNull);
      await tester.runAsync(() async {
        final codec = await ui.instantiateImageCodec(saved!);
        final image = (await codec.getNextFrame()).image;
        expect(image.width, image.height);
        expect(image.width, lessThanOrEqualTo(256));
        final data = (await image.toByteData())!;
        expect(data.getUint8(3), 0, reason: 'the corner should be transparent');
        image.dispose();
        codec.dispose();
      });
    },
  );

  test('migrates a custom icon from fallback to hardware identity', () async {
    final directory = Directory.systemTemp.createTempSync(
      'mjolnir-icon-migrate-',
    );
    addTearDown(() => directory.deleteSync(recursive: true));
    final bytes = File('assets/android_versions/15.png').readAsBytesSync();
    final store = DeviceIconStore(directory: directory);
    await store.load();
    await store.save('bonjour:adb-test-phone', bytes);
    await store.migrateIdentity('bonjour:adb-test-phone', 'hardware:serial-1');
    expect(store.iconForIdentity('bonjour:adb-test-phone'), isNull);
    expect(store.iconForIdentity('hardware:serial-1'), bytes);
    final reopened = DeviceIconStore(directory: directory);
    await reopened.load();
    expect(reopened.iconForIdentity('hardware:serial-1'), bytes);
  });

  testWidgets('disables drop targets while a modal route is open', (
    tester,
  ) async {
    final temp = Directory.systemTemp.createTempSync(
      'mjolnir-modal-drop-widget-',
    );
    addTearDown(() => temp.deleteSync(recursive: true));
    final workspace = (await tester.runAsync(
      () => MjolnirWorkspace.create(temp),
    ))!;
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: [appRouteTracker],
        home: DeviceDetailPage(
          device: Device('modal-test', 'device', '', 'Modal Phone'),
          adbPath: 'unused',
          workspace: workspace,
          onSaveIcon: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    DropTarget quickDrop() => tester.widget<DropTarget>(
      find.byKey(const Key('quick-actions-drop-target')),
    );
    DropTarget iconDrop() => tester.widget<DropTarget>(
      find.byKey(const Key('device-icon-drop-target')),
    );
    expect(quickDrop().enable, isTrue);
    expect(iconDrop().enable, isTrue);

    final pageContext = tester.element(find.byType(DeviceDetailPage));
    unawaited(
      showDialog<void>(
        context: pageContext,
        builder: (_) => const AlertDialog(title: Text('测试弹窗')),
      ),
    );
    await tester.pumpAndSettle();
    expect(quickDrop().enable, isFalse);
    expect(iconDrop().enable, isFalse);

    Navigator.of(pageContext).pop();
    await tester.pumpAndSettle();
    expect(quickDrop().enable, isTrue);
    expect(iconDrop().enable, isTrue);
  });
}
