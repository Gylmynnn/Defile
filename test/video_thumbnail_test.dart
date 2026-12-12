import 'dart:io';
import 'dart:typed_data';

import 'package:defile/src/features/file_explorer/utils/video_thumbnail.dart';
import 'package:flutter_test/flutter_test.dart';

bool _hasFfmpeg() {
  try {
    return Process.runSync('ffmpeg', <String>['-version']).exitCode == 0;
  } catch (_) {
    return false;
  }
}

void main() {
  final bool hasFfmpeg = _hasFfmpeg();
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('defile_video_frame_');
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  test('extracts the first frame as JPEG', () async {
    final String path = '${dir.path}/tiny.mp4';
    final ProcessResult made = Process.runSync('ffmpeg', <String>[
      '-v',
      'error',
      '-f',
      'lavfi',
      '-i',
      'color=c=red:s=64x48:d=1',
      '-pix_fmt',
      'yuv420p',
      '-frames:v',
      '1',
      path,
    ]);
    expect(made.exitCode, 0);

    final Uint8List? frame = await videoFrameFor(path, '1');
    expect(frame, isNotNull);
    expect(frame!.length, greaterThan(2));
    // JPEG start-of-image marker.
    expect(frame[0], 0xFF);
    expect(frame[1], 0xD8);

    // The result is cached per path + revision.
    final Future<Uint8List?> first = videoFrameFor(path, '2');
    final Future<Uint8List?> second = videoFrameFor(path, '2');
    expect(identical(first, second), isTrue);
    expect(await first, isNotNull);
  }, skip: hasFfmpeg ? false : 'ffmpeg not installed');

  test('returns null for a missing file', () async {
    expect(await videoFrameFor('${dir.path}/nope.mp4', '1'), isNull);
  }, skip: hasFfmpeg ? false : 'ffmpeg not installed');

  test('returns null for a non-video file', () async {
    final File file = File('${dir.path}/notes.txt')
      ..writeAsStringSync('not a video');
    expect(await videoFrameFor(file.path, '1'), isNull);
  }, skip: hasFfmpeg ? false : 'ffmpeg not installed');
}
