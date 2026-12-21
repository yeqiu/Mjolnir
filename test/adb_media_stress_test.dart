import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mjolnir/services/adb_media_service.dart';

void main() {
  final serial = Platform.environment['MJOLNIR_TEST_SERIAL'];
  final adb = Platform.environment['MJOLNIR_TEST_ADB'];
  final stressEnabled =
      Platform.environment['MJOLNIR_TEST_MEDIA_STRESS'] == '1';

  test(
    'loads a large MediaStore image library within an acceptable time',
    () async {
      final service = AdbMediaService(adbPath: adb!, serial: serial!);
      final beforeRss = ProcessInfo.currentRss;
      final stopwatch = Stopwatch()..start();
      final items = await service.loadLibrary();
      stopwatch.stop();
      final afterRss = ProcessInfo.currentRss;
      final stressImages = items
          .where(
            (item) =>
                item.isImage &&
                RegExp(r'^stress_\d{4}\.png$').hasMatch(item.displayName),
          )
          .toList();
      final filterWatch = Stopwatch()..start();
      final filtered = filterAdbMedia(items, type: AdbMediaType.image, query: 'stress_09');
      filterWatch.stop();
      final thumbWatch = Stopwatch()..start();
      final thumbnails = await Future.wait(
        stressImages.take(12).map(service.loadThumbnail),
      );
      thumbWatch.stop();
      // ignore: avoid_print
      print(
        'items=${items.length} stress=${stressImages.length} '
        'loadMs=${stopwatch.elapsedMilliseconds} '
        'filterMs=${filterWatch.elapsedMilliseconds} '
        'first12ThumbsMs=${thumbWatch.elapsedMilliseconds} '
        'thumbs=${thumbnails.where((value) => value != null).length} '
        'rssBefore=$beforeRss rssAfter=$afterRss '
        'filtered=${filtered.length}',
      );
      expect(stressImages.length, greaterThanOrEqualTo(1000));
      for (var index = 1; index < items.length; index++) {
        expect(
          items[index - 1].dateAddedSeconds,
          greaterThanOrEqualTo(items[index].dateAddedSeconds),
        );
      }
      expect(stopwatch.elapsed, lessThan(const Duration(seconds: 15)));
      expect(thumbnails.every((value) => value != null), isTrue);
    },
    timeout: const Timeout(Duration(minutes: 3)),
    skip: serial == null || adb == null || !stressEnabled
        ? 'requires stress media environment'
        : false,
  );
}
