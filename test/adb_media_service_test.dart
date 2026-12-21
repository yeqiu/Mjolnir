import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mjolnir/services/adb_media_service.dart';
import 'package:mjolnir/services/mjolnir_workspace.dart';

void main() {
  final serial = Platform.environment['MJOLNIR_TEST_SERIAL'];
  final adb = Platform.environment['MJOLNIR_TEST_ADB'];

  test(
    'reads gallery metadata/thumbnails and copies selected media to computer',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'mjolnir-media-service-test-',
      );
      final workspace = await MjolnirWorkspace.create(temp);
      final service = AdbMediaService(adbPath: adb!, serial: serial!);
      final imageFixture = File('test/fixtures/sample_image.png');
      final videoFixture = File('test/fixtures/sample_video.mp4');
      expect(await imageFixture.exists(), isTrue);
      expect(await videoFixture.exists(), isTrue);

      final token = DateTime.now().microsecondsSinceEpoch;
      final imageName = 'mjolnir_test_image_$token.png';
      final videoName = 'mjolnir_test_video_$token.mp4';
      final imageRemote = '/sdcard/Android/media/com.mjolnir.test/$imageName';
      final videoRemote = '/sdcard/Android/media/com.mjolnir.test/$videoName';

      Future<ProcessResult> adbRun(List<String> args) =>
          Process.run(adb, ['-s', serial, ...args]);

      Future<void> deleteExactMedia(
        AdbMediaType type,
        String displayName,
        String fallbackPath,
      ) async {
        final uri = type == AdbMediaType.video
            ? 'content://media/external/video/media'
            : 'content://media/external/images/media';
        final query = await adbRun([
          'shell',
          'content query --uri $uri --projection _id:_display_name',
        ]);
        const marker = ', _display_name=';
        for (final rawLine in '${query.stdout}'.split('\n')) {
          final line = rawLine.endsWith('\r')
              ? rawLine.substring(0, rawLine.length - 1)
              : rawLine;
          if (!line.startsWith('Row:')) continue;
          final markerIndex = line.indexOf(marker);
          if (markerIndex < 0) continue;
          final name = line.substring(markerIndex + marker.length);
          if (name != displayName) continue;
          final id = RegExp(r'_id=(\d+)')
              .firstMatch(line.substring(0, markerIndex))
              ?.group(1);
          if (id == null) continue;
          await adbRun(['shell', 'content delete --uri $uri/$id']);
        }
        await adbRun(['shell', 'test -e $fallbackPath && rm $fallbackPath']);
      }

      try {
        var result = await adbRun([
          'shell',
          'mkdir -p /sdcard/Android/media/com.mjolnir.test',
        ]);
        expect(result.exitCode, 0, reason: '${result.stderr}');
        result = await adbRun(['push', imageFixture.path, imageRemote]);
        expect(result.exitCode, 0, reason: '${result.stderr}');
        result = await adbRun(['push', videoFixture.path, videoRemote]);
        expect(result.exitCode, 0, reason: '${result.stderr}');
        await adbRun([
          'shell',
          'am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE '
              '-d file://$imageRemote',
        ]);
        await adbRun([
          'shell',
          'am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE '
              '-d file://$videoRemote',
        ]);

        AdbMediaItem? imageItem;
        AdbMediaItem? videoItem;
        for (var attempt = 0; attempt < 30; attempt++) {
          final items = await service.loadLibrary();
          for (final item in items) {
            if (item.displayName == imageName) imageItem = item;
            if (item.displayName == videoName) videoItem = item;
          }
          // MediaStore may publish a row before the scan has populated its size.
          if (imageItem?.sizeBytes == await imageFixture.length() &&
              videoItem?.sizeBytes == await videoFixture.length()) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
        expect(imageItem, isNotNull, reason: '图片未进入 MediaStore');
        expect(videoItem, isNotNull, reason: '视频未进入 MediaStore');
        final image = imageItem!;
        final video = videoItem!;
        expect(image.type, AdbMediaType.image);
        expect(image.mimeType, startsWith('image/'));
        expect(image.sizeBytes, await imageFixture.length());
        expect(video.type, AdbMediaType.video);
        expect(video.mimeType, startsWith('video/'));
        expect(video.sizeBytes, await videoFixture.length());

        final imageThumbnail = await service.loadThumbnail(image);
        final videoThumbnail = await service.loadThumbnail(video);
        expect(imageThumbnail, isNotNull);
        expect(videoThumbnail, isNotNull);
        final imageThumb = imageThumbnail!;
        final videoThumb = videoThumbnail!;
        expect(imageThumb.length, greaterThan(100));
        expect(videoThumb.length, greaterThan(100));
        expect(imageThumb.take(3).toList(), [0xFF, 0xD8, 0xFF]);
        final imageThumbnailAgain = await service.loadThumbnail(image);
        expect(identical(imageThumbnailAgain, imageThumb), isTrue);

        final imageBytes = await imageFixture.readAsBytes();
        final videoBytes = await videoFixture.readAsBytes();

        expect(await workspace.fromAndroid.list().isEmpty, isTrue);

        final savedImage = await service.saveToComputer(
          image,
          workspace.fromAndroid,
        );
        final savedVideo = await service.saveToComputer(
          video,
          workspace.fromAndroid,
        );
        expect(savedImage.path, endsWith(imageName));
        expect(savedVideo.path, endsWith(videoName));
        expect(await savedImage.readAsBytes(), imageBytes);
        expect(await savedVideo.readAsBytes(), videoBytes);

        // Use real ADB I/O to exercise the cancellation cleanup without
        // unplugging the phone or consuming any of the user's media.
        final interrupted = Directory('${temp.path}/interrupted');
        final cancel = MediaDownloadCancelToken();
        await expectLater(
          service.saveToComputer(
            video,
            interrupted,
            cancelToken: cancel,
            onProgress: (received, _) {
              if (received > 0) cancel.cancel();
            },
          ),
          throwsA(isA<MediaDownloadCancelled>()),
        );
        expect(await interrupted.list().toList(), isEmpty);

        // Delete only the two uniquely named fixtures through MediaStore.
        await service.deleteItem(image);
        var remaining = await service.loadLibrary();
        expect(
          remaining.any((item) => item.contentUri == image.contentUri),
          isFalse,
        );
        expect(
          remaining.any((item) => item.contentUri == video.contentUri),
          isTrue,
        );
        final imageExists = await adbRun(['shell', 'test -e $imageRemote']);
        expect(imageExists.exitCode, 1, reason: '图片文件应一并删除');
        await service.deleteItem(video);
        remaining = await service.loadLibrary();
        expect(
          remaining.any((item) => item.contentUri == video.contentUri),
          isFalse,
        );
        final videoExists = await adbRun(['shell', 'test -e $videoRemote']);
        expect(videoExists.exitCode, 1, reason: '视频文件应一并删除');
      } finally {
        await deleteExactMedia(AdbMediaType.image, imageName, imageRemote);
        await deleteExactMedia(AdbMediaType.video, videoName, videoRemote);
        if (await temp.exists()) await temp.delete(recursive: true);
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
    skip: serial == null || adb == null ? 'requires device environment' : false,
  );
}
