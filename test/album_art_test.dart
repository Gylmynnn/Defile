import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:defile/src/features/file_explorer/utils/album_art.dart';
import 'package:flutter_test/flutter_test.dart';

/// 1x1 PNG, enough for the extractors to return non-empty image bytes.
final Uint8List _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk'
  '+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

Uint8List _be32(int value) => Uint8List.fromList(<int>[
  (value >> 24) & 0xFF,
  (value >> 16) & 0xFF,
  (value >> 8) & 0xFF,
  value & 0xFF,
]);

Uint8List _syncSafe(int value) => Uint8List.fromList(<int>[
  (value >> 21) & 0x7F,
  (value >> 14) & 0x7F,
  (value >> 7) & 0x7F,
  value & 0x7F,
]);

Uint8List _join(List<List<int>> parts) =>
    Uint8List.fromList(<int>[for (final List<int> part in parts) ...part]);

List<int> _box(String type, List<int> content) => <int>[
  ..._be32(8 + content.length),
  ...type.codeUnits,
  ...content,
];

Uint8List _flacWithCover() {
  final List<int> picture = <int>[
    ..._be32(3), // picture type: front cover
    ..._be32('image/png'.length),
    ...'image/png'.codeUnits,
    ..._be32(0), // description length
    ..._be32(1), // width
    ..._be32(1), // height
    ..._be32(32), // depth
    ..._be32(0), // colours
    ..._be32(_png.length),
    ..._png,
  ];
  return _join(<List<int>>[
    'fLaC'.codeUnits,
    <int>[
      0x80 | 6, // last block, type PICTURE
      (picture.length >> 16) & 0xFF,
      (picture.length >> 8) & 0xFF,
      picture.length & 0xFF,
    ],
    picture,
  ]);
}

Uint8List _id3WithCover() {
  final List<int> frameData = <int>[
    3, // UTF-8
    ...'image/png'.codeUnits,
    0, // MIME terminator
    3, // front cover
    0, // empty description
    ..._png,
  ];
  final List<int> frame = <int>[
    ...'APIC'.codeUnits,
    ..._be32(frameData.length),
    0,
    0, // flags
    ...frameData,
  ];
  return _join(<List<int>>[
    'ID3'.codeUnits,
    <int>[3, 0, 0], // v2.3, no flags
    _syncSafe(frame.length),
    frame,
  ]);
}

Uint8List _mp4WithCover() {
  final List<int> data = _box('data', <int>[
    ..._be32(14), // PNG data type
    ..._be32(0), // locale
    ..._png,
  ]);
  final List<int> covr = _box('covr', data);
  final List<int> ilst = _box('ilst', covr);
  final List<int> meta = _box('meta', <int>[..._be32(0), ...ilst]);
  final List<int> udta = _box('udta', meta);
  final List<int> moov = _box('moov', udta);
  final List<int> ftyp = _box('ftyp', <int>[...'isom'.codeUnits, ..._be32(0)]);
  return _join(<List<int>>[ftyp, moov]);
}

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('defile_album_art_');
  });

  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  Future<Uint8List?> extract(String name, Uint8List bytes) {
    final File file = File('${dir.path}/$name')..writeAsBytesSync(bytes);
    return readAlbumArt(file.path);
  }

  test('reads FLAC picture blocks', () async {
    final Uint8List? art = await extract('song.flac', _flacWithCover());
    expect(art, isNotNull);
    expect(art, equals(_png));
  });

  test('reads ID3v2 APIC frames', () async {
    final Uint8List? art = await extract('song.mp3', _id3WithCover());
    expect(art, isNotNull);
    expect(art, equals(_png));
  });

  test('reads MP4 covr atoms', () async {
    final Uint8List? art = await extract('song.m4a', _mp4WithCover());
    expect(art, isNotNull);
    expect(art, equals(_png));
  });

  test('returns null when no picture is embedded', () async {
    final File file = File('${dir.path}/plain.mp3')
      ..writeAsBytesSync(
        _join(<List<int>>[
          'ID3'.codeUnits,
          <int>[3, 0, 0],
          _syncSafe(0),
        ]),
      );
    expect(await readAlbumArt(file.path), isNull);
  });

  test('caches by path and revision', () async {
    final File file = File('${dir.path}/cached.flac')
      ..writeAsBytesSync(_flacWithCover());
    final Future<Uint8List?> first = albumArtFor(file.path, '1');
    final Future<Uint8List?> second = albumArtFor(file.path, '1');
    expect(identical(first, second), isTrue);
    expect(await first, equals(_png));
  });
}
