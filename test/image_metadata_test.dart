import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:defile/src/features/file_explorer/utils/image_metadata.dart';
import 'package:flutter_test/flutter_test.dart';

const String _oneByOnePngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('readImageDimensions / readMemoryImageDimensions', () {
    test('reads dimensions from an in-memory PNG', () async {
      final Uint8List bytes = base64Decode(_oneByOnePngBase64);
      expect(await readMemoryImageDimensions(bytes), (1, 1));
    });

    test('reads dimensions from a PNG file on disk', () async {
      final Directory dir = Directory.systemTemp.createTempSync(
        'defile_image_dim',
      );
      addTearDown(() => dir.deleteSync(recursive: true));
      final File file = File('${dir.path}/pixel.png')
        ..writeAsBytesSync(base64Decode(_oneByOnePngBase64));

      expect(await readImageDimensions(file.path), (1, 1));
    });

    test('returns null for invalid image bytes', () async {
      expect(
        await readMemoryImageDimensions(Uint8List.fromList([1, 2, 3, 4])),
        isNull,
      );
    });
  });

  group('describeColorProfile', () {
    test('reads a v2 text description from a JPEG APP2 ICC segment', () {
      final Uint8List profile = _iccProfile(
        _textDescriptionTag('sRGB IEC61966-2.1'),
      );

      expect(
        describeColorProfile(_jpegWithIcc(profile)),
        'sRGB',
      );
    });

    test('preserves the Display P3 profile name', () {
      final Uint8List profile = _iccProfile(_textDescriptionTag('Display P3'));

      expect(describeColorProfile(_jpegWithIcc(profile)), 'Display P3');
    });

    test('reads a v4 multi-localized description', () {
      final Uint8List profile = _iccProfile(
        _multiLocalizedTag('Adobe RGB (1998)'),
      );

      expect(describeColorProfile(_jpegWithIcc(profile)), 'Adobe RGB');
    });

    test('splits a profile across multiple APP2 chunks', () {
      final Uint8List profile = _iccProfile(_textDescriptionTag('Display P3'));
      final int middle = profile.length ~/ 2;

      final Uint8List data = _jpegWithIccChunks([
        profile.sublist(0, middle),
        profile.sublist(middle),
      ]);

      expect(describeColorProfile(data), 'Display P3');
    });

    test('reads an iCCP chunk from a PNG', () {
      final Uint8List profile = _iccProfile(_textDescriptionTag('Display P3'));

      expect(describeColorProfile(_pngWithIcc(profile)), 'Display P3');
    });

    test('reads an ICCP chunk from a WebP', () {
      final Uint8List profile = _iccProfile(_textDescriptionTag('Display P3'));

      expect(describeColorProfile(_webpWithIcc(profile)), 'Display P3');
    });

    test('returns null when no profile is embedded', () {
      final Uint8List jpeg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]);
      final Uint8List png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47]);
      final Uint8List webp = Uint8List.fromList(
        'RIFF\u0000\u0000\u0000\u0000WEBP'.codeUnits,
      );

      expect(describeColorProfile(jpeg), isNull);
      expect(describeColorProfile(png), isNull);
      expect(describeColorProfile(webp), isNull);
    });
  });
}

Uint8List _iccProfile(Uint8List tag) {
  const int tagOffset = 144;
  final int total = tagOffset + tag.length;
  final Uint8List profile = Uint8List(total);

  _writeU32(profile, 0, total);
  // One entry in the tag table.
  _writeU32(profile, 128, 1);
  profile.setAll(132, 'desc'.codeUnits);
  _writeU32(profile, 136, tagOffset);
  _writeU32(profile, 140, tag.length);
  profile.setAll(tagOffset, tag);

  return profile;
}

Uint8List _textDescriptionTag(String text) {
  final List<int> ascii = <int>[...text.codeUnits, 0];
  final List<int> data = <int>[
    ...'desc'.codeUnits,
    0, 0, 0, 0, // reserved
    ..._u32Bytes(ascii.length),
    ...ascii,
  ];
  while (data.length % 4 != 0) {
    data.add(0);
  }
  return Uint8List.fromList(data);
}

Uint8List _multiLocalizedTag(String text) {
  final List<int> string = <int>[
    for (final int unit in text.codeUnits) ...<int>[
      (unit >> 8) & 0xFF,
      unit & 0xFF,
    ],
  ];

  final List<int> data = <int>[
    ...'mluc'.codeUnits,
    0, 0, 0, 0, // reserved
    ..._u32Bytes(1), // record count
    ..._u32Bytes(12), // record size
    ...'en'.codeUnits,
    ...'US'.codeUnits,
    ..._u32Bytes(string.length),
    ..._u32Bytes(16 + 12), // string offset from the tag start
    ...string,
  ];
  while (data.length % 4 != 0) {
    data.add(0);
  }
  return Uint8List.fromList(data);
}

Uint8List _jpegWithIcc(Uint8List profile) => _jpegWithIccChunks([profile]);

Uint8List _jpegWithIccChunks(List<Uint8List> chunks) {
  final List<int> out = <int>[0xFF, 0xD8];

  for (int index = 0; index < chunks.length; index++) {
    final Uint8List chunk = chunks[index];
    final int payloadLength = 14 + chunk.length;
    out.addAll(<int>[0xFF, 0xE2]);
    out.addAll(_u16Bytes(payloadLength + 2));
    out.addAll('ICC_PROFILE'.codeUnits);
    out.add(0);
    out.add(index + 1); // sequence
    out.add(chunks.length); // total
    out.addAll(chunk);
  }

  out.addAll(<int>[0xFF, 0xD9]);
  return Uint8List.fromList(out);
}

Uint8List _pngWithIcc(Uint8List profile) {
  final Uint8List compressed = Uint8List.fromList(zlib.encode(profile));
  final List<int> chunk = <int>[
    ...'Defile'.codeUnits,
    0, // profile name terminator
    0, // compression method
    ...compressed,
  ];

  final List<int> out = <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  out.addAll(_u32Bytes(chunk.length));
  out.addAll('iCCP'.codeUnits);
  out.addAll(chunk);
  out.addAll(<int>[0, 0, 0, 0]); // CRC is not read by the parser
  out.addAll(<int>[0, 0, 0, 0]);
  out.addAll('IEND'.codeUnits);
  out.addAll(<int>[0, 0, 0, 0]);
  return Uint8List.fromList(out);
}

Uint8List _webpWithIcc(Uint8List profile) {
  final List<int> out = <int>[
    ...'RIFF'.codeUnits,
    0, 0, 0, 0, // RIFF size is not read by the parser
    ...'WEBP'.codeUnits,
    ...'ICCP'.codeUnits,
    ..._u32leBytes(profile.length),
    ...profile,
  ];
  if (profile.length.isOdd) out.add(0);
  return Uint8List.fromList(out);
}

List<int> _u16Bytes(int value) => <int>[(value >> 8) & 0xFF, value & 0xFF];

List<int> _u32Bytes(int value) => <int>[
  (value >> 24) & 0xFF,
  (value >> 16) & 0xFF,
  (value >> 8) & 0xFF,
  value & 0xFF,
];

List<int> _u32leBytes(int value) => <int>[
  value & 0xFF,
  (value >> 8) & 0xFF,
  (value >> 16) & 0xFF,
  (value >> 24) & 0xFF,
];

void _writeU32(Uint8List data, int offset, int value) {
  data[offset] = (value >> 24) & 0xFF;
  data[offset + 1] = (value >> 16) & 0xFF;
  data[offset + 2] = (value >> 8) & 0xFF;
  data[offset + 3] = value & 0xFF;
}