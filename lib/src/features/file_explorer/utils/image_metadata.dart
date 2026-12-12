import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// Pixel dimensions and embedded ICC profile name for an image, read straight
/// from the file header without decoding the full bitmap into memory.
class ImageMetadata {
  const ImageMetadata({this.width, this.height, this.colorProfile});

  final int? width;
  final int? height;

  /// Human-friendly profile name ("sRGB", "Display P3", ...), or `null` when
  /// the image carries no usable ICC profile.
  final String? colorProfile;
}

/// How much of the file header to scan for a colour profile. ICC profiles are
/// stored before the pixel data, so this comfortably covers real-world files
/// while keeping a preview selection cheap.
const int _maxHeaderBytes = 512 * 1024;

/// Reads [path]'s dimensions and colour profile. Returns `null` only when
/// neither could be determined (unreadable or undecodable file).
Future<ImageMetadata?> readImageMetadata(String path) async {
  final (int, int)? size = await readImageDimensions(path);
  final String? profile = await _readColorProfile(path);
  if (size == null && profile == null) return null;

  return ImageMetadata(
    width: size?.$1,
    height: size?.$2,
    colorProfile: profile,
  );
}

/// Reads only the pixel dimensions `(width, height)` of an image file without
/// decoding its full bitmap or scanning for an ICC profile.
Future<(int, int)?> readImageDimensions(String path) {
  return _readDimensionsFromBuffer(() => ui.ImmutableBuffer.fromFilePath(path));
}

/// Reads only the pixel dimensions `(width, height)` of an encoded image in
/// memory without decoding its full bitmap.
Future<(int, int)?> readMemoryImageDimensions(Uint8List bytes) {
  return _readDimensionsFromBuffer(
    () => ui.ImmutableBuffer.fromUint8List(bytes),
  );
}

Future<(int, int)?> _readDimensionsFromBuffer(
  Future<ui.ImmutableBuffer> Function() loadBuffer,
) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  try {
    buffer = await loadBuffer();
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    if (descriptor.width <= 0 || descriptor.height <= 0) return null;
    return (descriptor.width, descriptor.height);
  } catch (_) {
    return null;
  } finally {
    descriptor?.dispose();
    buffer?.dispose();
  }
}

Future<String?> _readColorProfile(String path) async {
  RandomAccessFile? handle;
  try {
    final File file = File(path);
    final int length = await file.length();
    final int readLength = length < _maxHeaderBytes ? length : _maxHeaderBytes;
    if (readLength <= 0) return null;

    handle = await file.open();
    final Uint8List bytes = await handle.read(readLength);
    return describeColorProfile(bytes);
  } catch (_) {
    return null;
  } finally {
    try {
      await handle?.close();
    } catch (_) {
      // Nothing to do: the read already failed or the handle is gone.
    }
  }
}

/// Extracts a friendly colour-profile name from an encoded image header.
///
/// Supports the formats Defile previews natively: JPEG (APP2 ICC segments),
/// PNG (`iCCP` chunk) and WebP (`ICCP` chunk). Returns `null` for anything
/// else or when no profile is embedded.
String? describeColorProfile(Uint8List data) {
  final Uint8List? icc = _iccBytes(data);
  if (icc == null) return null;
  return _friendlyProfileName(_iccDescription(icc));
}

Uint8List? _iccBytes(Uint8List data) {
  if (data.length >= 2 && data[0] == 0xFF && data[1] == 0xD8) {
    return _jpegIcc(data);
  }
  if (data.length >= 8 &&
      data[0] == 0x89 &&
      data[1] == 0x50 &&
      data[2] == 0x4E &&
      data[3] == 0x47) {
    return _pngIcc(data);
  }
  if (data.length >= 12 && _ascii(data, 0, 4) == 'RIFF') {
    return _webpIcc(data);
  }
  return null;
}

Uint8List? _jpegIcc(Uint8List data) {
  final Map<int, Uint8List> chunks = <int, Uint8List>{};
  int expected = 0;
  int offset = 2;

  while (offset + 1 < data.length) {
    if (data[offset] != 0xFF) {
      offset++;
      continue;
    }

    final int marker = data[offset + 1];
    if (marker == 0xFF) {
      offset++;
      continue;
    }
    if (marker == 0xD8 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
      offset += 2;
      continue;
    }
    // Start of scan / end of image: no more metadata segments follow.
    if (marker == 0xDA || marker == 0xD9) break;

    if (offset + 4 > data.length) break;
    final int segmentLength = (data[offset + 2] << 8) | data[offset + 3];
    if (segmentLength < 2) break;

    final int payloadStart = offset + 4;
    final int payloadEnd = offset + 2 + segmentLength;
    if (payloadEnd > data.length) break;

    // APP2 + "ICC_PROFILE\0" + sequence + total, then the profile chunk.
    if (marker == 0xE2 &&
        payloadStart + 14 <= payloadEnd &&
        _ascii(data, payloadStart, 11) == 'ICC_PROFILE') {
      final int sequence = data[payloadStart + 12];
      final int total = data[payloadStart + 13];
      if (total > 0 && sequence > 0) {
        expected = total;
        chunks[sequence] = data.sublist(payloadStart + 14, payloadEnd);
      }
    }

    offset = payloadEnd;
  }

  return _joinChunks(chunks, expected);
}

Uint8List? _pngIcc(Uint8List data) {
  int offset = 8;

  while (offset + 8 <= data.length) {
    final int length = _u32(data, offset);
    final String type = _ascii(data, offset + 4, 4);
    final int dataStart = offset + 8;
    final int dataEnd = dataStart + length;
    // The trailing 4 bytes are the chunk CRC; bail if the header is cut off.
    if (dataEnd + 4 > data.length) break;

    if (type == 'iCCP') {
      // profile name (NUL-terminated) + compression method + zlib data.
      int nameEnd = dataStart;
      while (nameEnd < dataEnd && data[nameEnd] != 0) {
        nameEnd++;
      }
      if (nameEnd + 2 <= dataEnd && data[nameEnd + 1] == 0) {
        try {
          return Uint8List.fromList(zlib.decode(data.sublist(nameEnd + 2, dataEnd)));
        } catch (_) {
          return null;
        }
      }
      return null;
    }
    if (type == 'IDAT' || type == 'IEND') break;

    offset = dataEnd + 4;
  }

  return null;
}

Uint8List? _webpIcc(Uint8List data) {
  if (_ascii(data, 8, 4) != 'WEBP') return null;

  int offset = 12;
  while (offset + 8 <= data.length) {
    final String fourcc = _ascii(data, offset, 4);
    final int size = _u32le(data, offset + 4);
    final int dataStart = offset + 8;
    final int dataEnd = dataStart + size;

    if (dataEnd > data.length) {
      if (fourcc == 'ICCP') return data.sublist(dataStart);
      break;
    }
    if (fourcc == 'ICCP') return data.sublist(dataStart, dataEnd);

    // Chunks are padded to an even number of bytes.
    offset = dataEnd + (size.isOdd ? 1 : 0);
  }

  return null;
}

Uint8List? _joinChunks(Map<int, Uint8List> chunks, int expected) {
  if (chunks.isEmpty) return null;

  final int count = expected > 0 ? expected : chunks.length;
  final BytesBuilder builder = BytesBuilder(copy: false);
  for (int index = 1; index <= count; index++) {
    final Uint8List? chunk = chunks[index];
    if (chunk == null) return null;
    builder.add(chunk);
  }
  return builder.toBytes();
}

String? _iccDescription(Uint8List icc) {
  if (icc.length < 132) return null;

  final int tagCount = _u32(icc, 128);
  if (tagCount <= 0 || tagCount > 4096) return null;

  for (int index = 0; index < tagCount; index++) {
    final int entry = 132 + index * 12;
    if (entry + 12 > icc.length) break;

    final String signature = _ascii(icc, entry, 4);
    if (signature != 'desc' && signature != 'dmdd') continue;

    final int tagOffset = _u32(icc, entry + 4);
    final int tagSize = _u32(icc, entry + 8);
    if (tagSize < 12 || tagOffset + tagSize > icc.length) continue;

    final String type = _ascii(icc, tagOffset, 4);
    if (type == 'desc' || type == 'text') {
      final int asciiLength = _u32(icc, tagOffset + 8);
      final int start = tagOffset + 12;
      final int end = math.min(start + asciiLength, tagOffset + tagSize);
      final String value = _cString(icc, start, end);
      if (value.isNotEmpty) return value;
    } else if (type == 'mluc') {
      final String? value = _mluc(icc, tagOffset, tagSize);
      if (value != null && value.isNotEmpty) return value;
    }
  }

  return null;
}

String? _mluc(Uint8List icc, int tagOffset, int tagSize) {
  final int count = _u32(icc, tagOffset + 8);
  final int recordSize = _u32(icc, tagOffset + 12);
  if (count <= 0 || recordSize < 12) return null;

  final int recordsStart = tagOffset + 16;
  String? fallback;

  for (int index = 0; index < count; index++) {
    final int record = recordsStart + index * recordSize;
    if (record + 12 > icc.length) break;

    final int length = _u32(icc, record + 4);
    final int stringOffset = _u32(icc, record + 8);
    final int start = tagOffset + stringOffset;
    final int end = start + length;
    if (length == 0 || end > icc.length || end > tagOffset + tagSize) {
      continue;
    }

    final String value = _utf16be(icc, start, end);
    if (value.isEmpty) continue;

    // Prefer the English record, otherwise remember the first one.
    if (_ascii(icc, record, 2) == 'en') return value;
    fallback ??= value;
  }

  return fallback;
}

String? _friendlyProfileName(String? description) {
  if (description == null) return null;

  final String value = description.trim();
  if (value.isEmpty) return null;

  final String lower = value.toLowerCase();
  if (lower.contains('srgb')) return 'sRGB';
  if (lower.contains('display p3') || lower.contains('displayp3')) {
    return 'Display P3';
  }
  if (lower.contains('adobe rgb')) return 'Adobe RGB';
  if (lower.contains('prophoto')) return 'ProPhoto RGB';
  if (lower.contains('dci-p3') || lower.contains('dcip3')) return 'DCI-P3';
  if (lower.contains('rec. 2020') || lower.contains('rec2020')) {
    return 'Rec. 2020';
  }
  if (lower.contains('generic rgb')) return 'Generic RGB';
  if (lower.contains('gray') || lower.contains('grey')) return 'Grayscale';

  return value;
}

String _cString(Uint8List data, int start, int end) {
  int limit = end;
  for (int index = start; index < end; index++) {
    if (data[index] == 0) {
      limit = index;
      break;
    }
  }
  return _ascii(data, start, limit - start).trim();
}

String _utf16be(Uint8List data, int start, int end) {
  final StringBuffer buffer = StringBuffer();
  for (int index = start; index + 1 < end; index += 2) {
    final int code = (data[index] << 8) | data[index + 1];
    if (code == 0) break;
    buffer.writeCharCode(code);
  }
  return buffer.toString().trim();
}

String _ascii(Uint8List data, int offset, int length) {
  if (offset < 0 || length <= 0 || offset + length > data.length) return '';
  return String.fromCharCodes(data, offset, offset + length);
}

int _u32(Uint8List data, int offset) {
  if (offset < 0 || offset + 4 > data.length) return 0;
  return (data[offset] << 24) |
      (data[offset + 1] << 16) |
      (data[offset + 2] << 8) |
      data[offset + 3];
}

int _u32le(Uint8List data, int offset) {
  if (offset < 0 || offset + 4 > data.length) return 0;
  return data[offset] |
      (data[offset + 1] << 8) |
      (data[offset + 2] << 16) |
      (data[offset + 3] << 24);
}