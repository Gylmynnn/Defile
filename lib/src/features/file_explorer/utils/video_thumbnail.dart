import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Extracts a video's first frame as encoded image bytes (JPEG) through
/// `ffmpeg`, so it can be shown as a list thumbnail and in the preview pane.
///
/// The result is cached per path + revision and extraction is throttled to a
/// couple of concurrent processes, so scrolling a folder of videos does not
/// spawn one ffmpeg per file. Returns `null` when ffmpeg is missing, the file
/// cannot be decoded, or it has no video stream.
Future<Uint8List?> videoFrameFor(String path, String revision) {
  final String key = '$path\u0000$revision';
  final Future<Uint8List?>? cached = _frameCache[key];
  if (cached != null) {
    _frameOrder
      ..remove(key)
      ..add(key);
    return cached;
  }

  final Future<Uint8List?> future = _extractFirstFrame(path);
  _frameCache[key] = future;
  _frameOrder.add(key);
  while (_frameOrder.length > _maxCacheEntries) {
    _frameCache.remove(_frameOrder.removeAt(0));
  }
  return future;
}

const int _maxCacheEntries = 60;
const int _maxConcurrent = 2;
const Duration _extractTimeout = Duration(seconds: 20);

final Map<String, Future<Uint8List?>> _frameCache =
    <String, Future<Uint8List?>>{};
final List<String> _frameOrder = <String>[];

int _active = 0;
final List<Completer<void>> _waiters = <Completer<void>>[];

Future<Uint8List?> _extractFirstFrame(String path) async {
  await _acquire();
  try {
    final ProcessResult result = await Process.run(
      'ffmpeg',
      <String>[
        '-nostdin',
        '-v',
        'error',
        '-an',
        '-i',
        path,
        '-frames:v',
        '1',
        '-vf',
        'scale=640:-2',
        '-f',
        'image2pipe',
        '-vcodec',
        'mjpeg',
        '-',
      ],
      stdoutEncoding: null,
      stderrEncoding: utf8,
    ).timeout(_extractTimeout);

    if (result.exitCode != 0) return null;
    final Object? out = result.stdout;
    if (out is! List<int> || out.isEmpty) return null;
    return out is Uint8List ? out : Uint8List.fromList(out);
  } catch (_) {
    return null;
  } finally {
    _release();
  }
}

Future<void> _acquire() async {
  if (_active < _maxConcurrent) {
    _active++;
    return;
  }
  final Completer<void> completer = Completer<void>();
  _waiters.add(completer);
  await completer.future;
}

void _release() {
  if (_waiters.isNotEmpty) {
    _waiters.removeAt(0).complete();
  } else {
    _active--;
  }
}
