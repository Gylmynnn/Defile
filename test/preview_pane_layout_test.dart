import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:defile/src/features/file_explorer/views/widgets/preview_panel.dart';
import 'package:defile/src/rust/api/file_entry.dart' as rust;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// A 1x1 transparent PNG, enough for the frame to resolve a size without
/// depending on a real photo on disk.
const String _pngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

Future<Uint8List> _encodeSolidPng(int width, int height) async {
  final ui.PictureRecorder recorder = ui.PictureRecorder();
  final ui.Canvas canvas = ui.Canvas(recorder);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = const Color(0xFF336699),
  );
  final ui.Picture picture = recorder.endRecording();
  final ui.Image image = await picture.toImage(width, height);
  final ByteData? data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

void main() {
  group('previewDecodeExtent', () {
    test('supersamples 2x and quantizes to 128px buckets', () {
      expect(previewDecodeExtent(292, 1.0), 640);
      expect(previewDecodeExtent(300, 1.0), 640);
      expect(previewDecodeExtent(292, 1.25), 768);
      expect(previewDecodeExtent(292, 2.0), 1280);
    });

    test('caps at 1536px and clamps invalid/tiny extents to 128px', () {
      expect(previewDecodeExtent(772, 2.0), 1536);
      expect(previewDecodeExtent(0, 1.0), 128);
      expect(previewDecodeExtent(double.infinity, 1.0), 128);
    });

    test('skips resizing when source is already smaller than target', () {
      expect(cappedPreviewSourceExtent(640, 320), isNull);
      expect(cappedPreviewSourceExtent(640, 640), isNull);
      expect(cappedPreviewSourceExtent(640, 1600), 640);
      expect(cappedPreviewSourceExtent(640, null), 640);
    });
  });

  testWidgets('preview pane packs the image and info card to the top', (
    tester,
  ) async {
    final Directory dir = Directory.systemTemp.createTempSync(
      'defile_preview_layout',
    );
    addTearDown(() => dir.deleteSync(recursive: true));
    final File image = File('${dir.path}/photo.png')
      ..writeAsBytesSync(base64Decode(_pngBase64));

    final rust.FileEntry entry = rust.FileEntry(
      name: 'photo.png',
      path: image.path,
      isDirectory: false,
      isFile: true,
      sizeBytes: BigInt.from(1024),
      modifiedSeconds: 0,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 360,
              height: 800,
              child: PreviewPane(file: entry),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);

    final Finder card = find.byType(PreviewInfoCard);
    expect(card, findsOneWidget);

    final Rect cardRect = tester.getRect(card);
    // The card follows the picture near the top instead of being pinned to
    // the bottom of the pane.
    expect(cardRect.top, lessThan(400));
    expect(cardRect.bottom, lessThan(800));
  });

  testWidgets('large preview image decodes at 2x quantized width with medium filter', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetDevicePixelRatio);

    final Directory dir = Directory.systemTemp.createTempSync(
      'defile_preview_quality',
    );
    addTearDown(() => dir.deleteSync(recursive: true));

    final File largeFile = File('${dir.path}/large.png');
    await tester.runAsync(() async {
      final Uint8List pngBytes = await _encodeSolidPng(1600, 1200);
      largeFile.writeAsBytesSync(pngBytes);
    });

    final rust.FileEntry entry = rust.FileEntry(
      name: 'large.png',
      path: largeFile.path,
      isDirectory: false,
      isFile: true,
      sizeBytes: BigInt.from(largeFile.lengthSync()),
      modifiedSeconds: 1,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 320,
            height: 800,
            child: PreviewPane(file: entry),
          ),
        ),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    final Image imageWidget = tester.widget<Image>(find.byType(Image));
    expect(imageWidget.filterQuality, FilterQuality.medium);
    expect(imageWidget.gaplessPlayback, isTrue);
    expect(imageWidget.image, isA<ResizeImage>());
    final ResizeImage resized = imageWidget.image as ResizeImage;
    // 320 - 28 padding = 292 logical px -> 2x = 584 -> 640px bucket.
    expect(resized.width, 640);
  });

  testWidgets('small preview image skips ResizeImage wrapping', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetDevicePixelRatio);

    final Directory dir = Directory.systemTemp.createTempSync(
      'defile_preview_small',
    );
    addTearDown(() => dir.deleteSync(recursive: true));

    final File tinyFile = File('${dir.path}/tiny.png')
      ..writeAsBytesSync(base64Decode(_pngBase64));

    final rust.FileEntry entry = rust.FileEntry(
      name: 'tiny.png',
      path: tinyFile.path,
      isDirectory: false,
      isFile: true,
      sizeBytes: BigInt.from(tinyFile.lengthSync()),
      modifiedSeconds: 1,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 320,
            height: 800,
            child: PreviewPane(file: entry),
          ),
        ),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();

    final Image imageWidget = tester.widget<Image>(find.byType(Image));
    expect(imageWidget.image, isA<FileImage>());
  });
}
