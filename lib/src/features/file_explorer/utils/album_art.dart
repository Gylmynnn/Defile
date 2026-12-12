import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// Reads embedded album art from common audio containers without decoding the
/// audio itself: ID3v2 (MP3/WAV/AIFF), FLAC pictures, MP4/M4A `covr`, and
/// Ogg/Opus `METADATA_BLOCK_PICTURE`.
///
/// Returns the raw encoded cover bytes (JPEG/PNG), or `null` when the file has
/// no usable picture. Every parser is defensive: a malformed frame simply
/// falls through to `null` and the caller keeps its normal file icon.
Future<Uint8List?> readAlbumArt(String path) async {
  RandomAccessFile? handle;
  try {
    final File file = File(path);
    final int length = await file.length();
    if (length < 16) return null;

    handle = await file.open();
    final Uint8List? head = await _readAt(handle, 0, 16);
    if (head == null) return null;

    Uint8List? art;
    if (_startsWith(head, 0, 'ID3')) {
      art = await _readId3(handle, 0, length);
    } else if (_startsWith(head, 0, 'fLaC')) {
      art = await _readFlac(handle, length);
    } else if (_startsWith(head, 0, 'OggS')) {
      art = await _readOgg(handle, length);
    } else if (_startsWith(head, 0, 'RIFF') && _ascii(head, 8, 4) == 'WAVE') {
      art = await _readRiff(handle, length);
    } else if (_startsWith(head, 0, 'FORM')) {
      art = await _readAiff(handle, length);
    } else if (_ascii(head, 4, 4) == 'ftyp') {
      art = await _readMp4(handle, length);
    }

    // Copy out of the parser's backing buffer so a big tag/moov block is not
    // kept alive by the returned view.
    return art == null ? null : Uint8List.fromList(art);
  } catch (_) {
    return null;
  } finally {
    try {
      await handle?.close();
    } catch (_) {
      // Already closed or the read failed; nothing useful to do.
    }
  }
}

// Bounded, revision-keyed cache. Album art bytes are small, so an entry cap is
// enough to keep a whole album folder warm without unbounded growth.
const int _maxCacheEntries = 80;
const int _maxPictureBytes = 3 * 1024 * 1024;
const int _maxTagBytes = 16 * 1024 * 1024;

final Map<String, Future<Uint8List?>> _albumArtCache =
    <String, Future<Uint8List?>>{};
final List<String> _albumArtOrder = <String>[];

/// Cached [readAlbumArt] keyed by path + [revision] (usually mtime), so list
/// rebuilds never re-read the same file.
Future<Uint8List?> albumArtFor(String path, String revision) {
  final String key = '$path\u0000$revision';
  final Future<Uint8List?>? cached = _albumArtCache[key];
  if (cached != null) {
    _albumArtOrder
      ..remove(key)
      ..add(key);
    return cached;
  }

  final Future<Uint8List?> future = readAlbumArt(path);
  _albumArtCache[key] = future;
  _albumArtOrder.add(key);
  while (_albumArtOrder.length > _maxCacheEntries) {
    _albumArtCache.remove(_albumArtOrder.removeAt(0));
  }
  return future;
}

// ==========================================
// ID3v2 (MP3, WAV/AIFF ID3 chunks)
// ==========================================

Future<Uint8List?> _readId3(RandomAccessFile file, int base, int length) async {
  final Uint8List? header = await _readAt(file, base, 10);
  if (header == null || !_startsWith(header, 0, 'ID3')) return null;

  final int major = header[3];
  if (major < 2 || major > 4) return null;
  final int flags = header[5];
  final int size = _syncSafe(header, 6);
  if (size <= 0 || size > _maxTagBytes) return null;

  final int bodyStart = base + 10;
  final int bodyEnd = math.min(bodyStart + size, length);
  Uint8List? body = await _readAt(file, bodyStart, bodyEnd - bodyStart);
  if (body == null) return null;
  if ((flags & 0x80) != 0) body = _deunsynchronise(body);

  int cursor = 0;
  if ((flags & 0x40) != 0) {
    // Extended header: size excludes itself in v2.3, includes itself in v2.4.
    if (body.length < 4) return null;
    if (major == 3) {
      cursor = 4 + _be32(body, 0);
    } else if (major == 4) {
      cursor = _syncSafe(body, 0);
    }
    if (cursor < 0 || cursor >= body.length) return null;
  }

  while (cursor + 6 <= body.length) {
    final int frameSize;
    final String id;
    int frameHeader;
    if (major == 2) {
      id = _ascii(body, cursor, 3);
      if (!_isFrameId(id)) break;
      frameSize =
          (body[cursor + 3] << 16) | (body[cursor + 4] << 8) | body[cursor + 5];
      frameHeader = 6;
    } else {
      id = _ascii(body, cursor, 4);
      if (!_isFrameId(id)) break;
      frameSize = major == 4
          ? _syncSafe(body, cursor + 4)
          : _be32(body, cursor + 4);
      frameHeader = 10;
    }

    final int dataStart = cursor + frameHeader;
    final int dataEnd = dataStart + frameSize;
    if (frameSize <= 0 || dataEnd > body.length) break;

    if (id == 'APIC' || id == 'PIC') {
      return _apicImage(body, dataStart, dataEnd, major);
    }

    cursor = dataEnd;
  }
  return null;
}

bool _isFrameId(String id) {
  if (id.isEmpty) return false;
  for (int i = 0; i < id.length; i++) {
    final int c = id.codeUnitAt(i);
    final bool ok =
        (c >= 0x30 && c <= 0x39) || // 0-9
        (c >= 0x41 && c <= 0x5A); // A-Z
    if (!ok) return false;
  }
  return true;
}

Uint8List? _apicImage(Uint8List data, int start, int end, int major) {
  int p = start;
  if (p >= end) return null;
  final int encoding = data[p++];

  if (major == 2) {
    // PIC: encoding, 3-char format, picture type, description, data.
    if (p + 3 > end) return null;
    p += 3;
    if (p >= end) return null;
    p += 1; // picture type
  } else {
    // APIC: encoding, MIME (latin-1, NUL), picture type, description, data.
    final int mimeEnd = _indexOfByte(data, 0, p, end);
    if (mimeEnd < 0) return null;
    p = mimeEnd + 1;
    if (p >= end) return null;
    p += 1; // picture type
  }

  final int descEnd = (encoding == 1 || encoding == 2)
      ? _indexOfUtf16Terminator(data, p, end)
      : _indexOfByte(data, 0, p, end);
  if (descEnd < 0) return null;
  p = descEnd + ((encoding == 1 || encoding == 2) ? 2 : 1);
  if (p >= end || end - p > _maxPictureBytes) return null;
  return Uint8List.sublistView(data, p, end);
}

// ==========================================
// FLAC / Ogg pictures
// ==========================================

Future<Uint8List?> _readFlac(RandomAccessFile file, int length) async {
  int offset = 4;
  int guard = 0;
  while (offset + 4 <= length && guard++ < 128) {
    final Uint8List? block = await _readAt(file, offset, 4);
    if (block == null) return null;
    final int type = block[0] & 0x7F;
    final int size = (block[1] << 16) | (block[2] << 8) | block[3];
    final int dataStart = offset + 4;
    if (size < 0 || dataStart + size > length) return null;

    if (type == 6) {
      if (size > _maxPictureBytes + 1024) return null;
      final Uint8List? picture = await _readAt(file, dataStart, size);
      return picture == null ? null : _flacPicture(picture);
    }
    offset = dataStart + size;
    if ((block[0] & 0x80) != 0) break; // last block
  }
  return null;
}

Uint8List? _flacPicture(Uint8List data) {
  int p = 0;
  final int end = data.length;
  if (p + 8 > end) return null;
  p += 4; // picture type
  final int mimeLength = _be32(data, p);
  p += 4;
  if (mimeLength < 0 || p + mimeLength > end) return null;
  p += mimeLength;
  if (p + 4 > end) return null;
  final int descLength = _be32(data, p);
  p += 4;
  if (descLength < 0 || p + descLength > end) return null;
  p += descLength;
  p += 16; // width, height, depth, colours
  if (p + 4 > end) return null;
  final int dataLength = _be32(data, p);
  p += 4;
  if (dataLength <= 0 || dataLength > _maxPictureBytes) return null;
  if (p + dataLength > end) return null;
  return Uint8List.sublistView(data, p, p + dataLength);
}

Future<Uint8List?> _readOgg(RandomAccessFile file, int length) async {
  // Vorbis/Opus comment headers sit near the start; a bounded scan keeps this
  // cheap for huge files.
  final int scan = math.min(length, 512 * 1024);
  final Uint8List? data = await _readAt(file, 0, scan);
  if (data == null) return null;

  int? marker = _indexOfAscii(data, 'METADATA_BLOCK_PICTURE=');
  if (marker != null) {
    final String? encoded = _readBase64(
      data,
      marker + 'METADATA_BLOCK_PICTURE='.length,
    );
    if (encoded != null) {
      try {
        return _flacPicture(base64Decode(encoded));
      } catch (_) {
        // Fall through to the legacy COVERART field.
      }
    }
  }

  marker = _indexOfAscii(data, 'COVERART=');
  if (marker != null) {
    final String? encoded = _readBase64(data, marker + 'COVERART='.length);
    if (encoded != null) {
      try {
        final Uint8List bytes = base64Decode(encoded);
        return bytes.isEmpty || bytes.length > _maxPictureBytes ? null : bytes;
      } catch (_) {
        return null;
      }
    }
  }
  return null;
}

// ==========================================
// MP4 / M4A
// ==========================================

Future<Uint8List?> _readMp4(RandomAccessFile file, int length) async {
  int offset = 0;
  int guard = 0;
  while (offset + 8 <= length && guard++ < 256) {
    final _BoxHeader? box = await _readBoxHeader(file, offset, length);
    if (box == null) return null;
    if (box.type == 'moov') {
      final int size = box.contentEnd - box.contentStart;
      if (size <= 0 || size > _maxTagBytes) return null;
      final Uint8List? moov = await _readAt(file, box.contentStart, size);
      return moov == null ? null : _mp4FindCover(moov);
    }
    offset = box.contentEnd;
  }
  return null;
}

Uint8List? _mp4FindCover(Uint8List moov) {
  int start = 0;
  int end = moov.length;

  final _Box? udta = _findBox(moov, start, end, 'udta');
  final _Box? meta = udta != null
      ? _findBox(moov, udta.start, udta.end, 'meta')
      : _findBox(moov, start, end, 'meta');
  if (meta == null) return null;

  // `meta` starts with a 4-byte version/flags word before its children.
  final int metaStart = meta.start + 4;
  if (metaStart >= meta.end) return null;
  final _Box? ilst = _findBox(moov, metaStart, meta.end, 'ilst');
  if (ilst == null) return null;
  final _Box? covr = _findBox(moov, ilst.start, ilst.end, 'covr');
  if (covr == null) return null;
  final _Box? data = _findBox(moov, covr.start, covr.end, 'data');
  if (data == null) return null;

  final int payload = data.start + 8; // data type (4) + locale (4)
  if (payload >= data.end || data.end - payload > _maxPictureBytes) return null;
  return Uint8List.sublistView(moov, payload, data.end);
}

Future<_BoxHeader?> _readBoxHeader(
  RandomAccessFile file,
  int offset,
  int length,
) async {
  final Uint8List? header = await _readAt(file, offset, 8);
  if (header == null) return null;
  final String type = _ascii(header, 4, 4);
  int size = _be32(header, 0);
  int contentStart = offset + 8;
  if (size == 1) {
    final Uint8List? large = await _readAt(file, offset + 8, 8);
    if (large == null) return null;
    size = _be64(large, 0);
    contentStart = offset + 16;
  } else if (size == 0) {
    size = length - offset;
  }
  if (size <= 0 || offset + size > length) return null;
  return _BoxHeader(type, contentStart, offset + size);
}

_Box? _findBox(Uint8List data, int start, int end, String type) {
  int offset = start;
  int guard = 0;
  while (offset + 8 <= end && guard++ < 512) {
    int size = _be32(data, offset);
    final String id = _ascii(data, offset + 4, 4);
    int headerLength = 8;
    if (size == 1) {
      if (offset + 16 > end) return null;
      size = _be64(data, offset + 8);
      headerLength = 16;
    } else if (size == 0) {
      size = end - offset;
    }
    if (size < headerLength || offset + size > end) return null;
    if (id == type) {
      return _Box(offset + headerLength, offset + size);
    }
    offset += size;
  }
  return null;
}

// ==========================================
// RIFF (WAV) / AIFF
// ==========================================

Future<Uint8List?> _readRiff(RandomAccessFile file, int length) async {
  int offset = 12;
  int guard = 0;
  while (offset + 8 <= length && guard++ < 512) {
    final Uint8List? header = await _readAt(file, offset, 8);
    if (header == null) return null;
    final String id = _ascii(header, 0, 4);
    final int size = _le32(header, 4);
    final int dataStart = offset + 8;
    if (size < 0 || dataStart + size > length) return null;
    if (id == 'ID3 ' || id == 'id3 ') {
      return _readId3(file, dataStart, length);
    }
    offset = dataStart + size + (size & 1);
  }
  return null;
}

Future<Uint8List?> _readAiff(RandomAccessFile file, int length) async {
  int offset = 12;
  int guard = 0;
  while (offset + 8 <= length && guard++ < 512) {
    final Uint8List? header = await _readAt(file, offset, 8);
    if (header == null) return null;
    final String id = _ascii(header, 0, 4);
    final int size = _be32(header, 4);
    final int dataStart = offset + 8;
    if (size < 0 || dataStart + size > length) return null;
    if (id == 'ID3 ' || id == 'id3 ') {
      return _readId3(file, dataStart, length);
    }
    offset = dataStart + size + (size & 1);
  }
  return null;
}

// ==========================================
// Helpers
// ==========================================

class _BoxHeader {
  const _BoxHeader(this.type, this.contentStart, this.contentEnd);

  final String type;
  final int contentStart;
  final int contentEnd;
}

class _Box {
  const _Box(this.start, this.end);

  final int start;
  final int end;
}

Future<Uint8List?> _readAt(RandomAccessFile file, int offset, int count) async {
  if (offset < 0 || count <= 0) return null;
  await file.setPosition(offset);
  final Uint8List data = await file.read(count);
  return data.isEmpty ? null : data;
}

Uint8List _deunsynchronise(Uint8List input) {
  final BytesBuilder out = BytesBuilder(copy: false);
  for (int i = 0; i < input.length; i++) {
    out.addByte(input[i]);
    if (input[i] == 0xFF && i + 1 < input.length && input[i + 1] == 0x00) {
      i++;
    }
  }
  return out.takeBytes();
}

int _syncSafe(Uint8List data, int offset) {
  if (offset + 4 > data.length) return 0;
  return ((data[offset] & 0x7F) << 21) |
      ((data[offset + 1] & 0x7F) << 14) |
      ((data[offset + 2] & 0x7F) << 7) |
      (data[offset + 3] & 0x7F);
}

int _be32(Uint8List data, int offset) {
  if (offset + 4 > data.length) return 0;
  return (data[offset] << 24) |
      (data[offset + 1] << 16) |
      (data[offset + 2] << 8) |
      data[offset + 3];
}

int _le32(Uint8List data, int offset) {
  if (offset + 4 > data.length) return 0;
  return data[offset] |
      (data[offset + 1] << 8) |
      (data[offset + 2] << 16) |
      (data[offset + 3] << 24);
}

int _be64(Uint8List data, int offset) {
  if (offset + 8 > data.length) return 0;
  int value = 0;
  for (int i = 0; i < 8; i++) {
    value = (value << 8) | data[offset + i];
  }
  return value;
}

String _ascii(Uint8List data, int offset, int count) {
  if (offset < 0 || offset + count > data.length) return '';
  final StringBuffer buffer = StringBuffer();
  for (int i = offset; i < offset + count; i++) {
    buffer.writeCharCode(data[i]);
  }
  return buffer.toString();
}

bool _startsWith(Uint8List data, int offset, String value) {
  if (offset + value.length > data.length) return false;
  for (int i = 0; i < value.length; i++) {
    if (data[offset + i] != value.codeUnitAt(i)) return false;
  }
  return true;
}

int _indexOfByte(Uint8List data, int value, int start, int end) {
  final int limit = math.min(end, data.length);
  for (int i = start; i < limit; i++) {
    if (data[i] == value) return i;
  }
  return -1;
}

int _indexOfUtf16Terminator(Uint8List data, int start, int end) {
  final int limit = math.min(end, data.length);
  for (int i = start; i + 1 < limit; i += 2) {
    if (data[i] == 0 && data[i + 1] == 0) return i;
  }
  return -1;
}

int? _indexOfAscii(Uint8List data, String needle) {
  if (needle.isEmpty) return null;
  final int first = needle.codeUnitAt(0);
  for (int i = 0; i + needle.length <= data.length; i++) {
    if (data[i] != first) continue;
    bool match = true;
    for (int j = 1; j < needle.length; j++) {
      if (data[i + j] != needle.codeUnitAt(j)) {
        match = false;
        break;
      }
    }
    if (match) return i;
  }
  return null;
}

String? _readBase64(Uint8List data, int start) {
  final StringBuffer buffer = StringBuffer();
  for (int i = start; i < data.length; i++) {
    final int c = data[i];
    final bool base64 =
        (c >= 0x41 && c <= 0x5A) ||
        (c >= 0x61 && c <= 0x7A) ||
        (c >= 0x30 && c <= 0x39) ||
        c == 0x2B || // +
        c == 0x2F || // /
        c == 0x3D; // =
    if (!base64) break;
    buffer.writeCharCode(c);
  }
  return buffer.isEmpty ? null : buffer.toString();
}
