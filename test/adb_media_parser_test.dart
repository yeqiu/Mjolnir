import 'package:flutter_test/flutter_test.dart';
import 'package:mjolnir/services/adb_media_service.dart';

void main() {
  test('parses MediaStore query output and keeps display names intact', () {
    const videoOutput = '''
Row: 0 _id=101, mime_type=video/mp4, duration=7541, _size=2429896, date_added=1797487381, width=1280, height=720, _display_name=clip, part=1.mp4
Row: 1 _id=102, mime_type=video/quicktime, duration=NULL, _size=0, date_added=NULL, width=NULL, height=NULL, _display_name=NULL
''';
    final videos = parseAdbMediaQuery(
      videoOutput,
      type: AdbMediaType.video,
    );
    expect(videos, hasLength(2));
    expect(videos.first.id, '101');
    expect(videos.first.displayName, 'clip, part=1.mp4');
    expect(videos.first.type, AdbMediaType.video);
    expect(videos.first.durationMs, 7541);
    expect(videos.first.width, 1280);
    expect(videos.first.height, 720);
    expect(videos.first.sizeBytes, 2429896);
    expect(
      videos.first.contentUri,
      'content://media/external/video/media/101',
    );
    expect(
      videos.first.thumbnailUri,
      'content://media/external/video/media/101/thumbnail',
    );
    expect(videos.first.dateAdded, isNotNull);
    expect(videos.last.displayName, '未命名视频 102');
    expect(videos.last.duration, isNull);
    expect(videos.last.width, isNull);
  });

  test('parses image rows separately from video rows', () {
    const imageOutput = '''
Row: 0 _id=201, mime_type=image/jpeg, _size=6532013, date_added=1797487381, width=4344, height=5792, _display_name=photo.jpg
''';
    final images = parseAdbMediaQuery(
      imageOutput,
      type: AdbMediaType.image,
    );
    expect(images, hasLength(1));
    expect(images.single.isImage, isTrue);
    expect(images.single.duration, isNull);
    expect(images.single.fileExtension, '.jpg');
    expect(
      images.single.contentUri,
      'content://media/external/images/media/201',
    );
    expect(images.single.thumbnailUri, endsWith('/thumbnail'));
  });

  test('filters all, images and videos with a filename query', () {
    final items = [
      const AdbMediaItem(
        id: '1',
        displayName: 'Beach Video.mp4',
        mimeType: 'video/mp4',
        type: AdbMediaType.video,
        sizeBytes: 10,
        dateAddedSeconds: 100,
      ),
      const AdbMediaItem(
        id: '2',
        displayName: 'Beach Photo.jpg',
        mimeType: 'image/jpeg',
        type: AdbMediaType.image,
        sizeBytes: 10,
        dateAddedSeconds: 200,
      ),
      const AdbMediaItem(
        id: '3',
        displayName: 'Screenshot.png',
        mimeType: 'image/png',
        type: AdbMediaType.image,
        sizeBytes: 10,
        dateAddedSeconds: 300,
      ),
    ];

    expect(filterAdbMedia(items), hasLength(3));
    expect(
      filterAdbMedia(items, type: AdbMediaType.image).map((e) => e.id),
      ['2', '3'],
    );
    expect(
      filterAdbMedia(items, type: AdbMediaType.video).map((e) => e.id),
      ['1'],
    );
    expect(
      filterAdbMedia(items, query: 'beach').map((e) => e.id),
      ['1', '2'],
    );
    expect(
      filterAdbMedia(
        items,
        type: AdbMediaType.image,
        query: 'beach',
      ).map((e) => e.id),
      ['2'],
    );
  });

  test('sorts combined images and videos by date added descending', () {
    final items = [
      const AdbMediaItem(
        id: 'old',
        displayName: 'old.jpg',
        mimeType: 'image/jpeg',
        type: AdbMediaType.image,
        sizeBytes: 10,
        dateAddedSeconds: 100,
      ),
      const AdbMediaItem(
        id: 'newest',
        displayName: 'newest.mp4',
        mimeType: 'video/mp4',
        type: AdbMediaType.video,
        sizeBytes: 10,
        dateAddedSeconds: 300,
      ),
      const AdbMediaItem(
        id: 'middle',
        displayName: 'middle.png',
        mimeType: 'image/png',
        type: AdbMediaType.image,
        sizeBytes: 10,
        dateAddedSeconds: 200,
      ),
    ];

    final sorted = sortAdbMediaByNewest(items);
    expect(sorted.map((item) => item.id), ['newest', 'middle', 'old']);
    expect(items.map((item) => item.id), ['old', 'newest', 'middle']);
  });
}
