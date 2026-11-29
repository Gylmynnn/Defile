import 'dart:convert';
import 'dart:io';

import 'package:defile/src/features/file_explorer/views/widgets/preview_panel.dart';
import 'package:defile/src/rust/api/file_entry.dart' as rust;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// A 1x1 transparent PNG, enough for the frame to resolve a size without
/// depending on a real photo on disk.
const String _pngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==';

void main() {
  testWidgets('preview pane packs the image and info card to the top', (
    tester,
  ) async {
    final Directory dir = Directory.systemTemp.createTempSync(
      'defile_preview_layout',
    );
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

    dir.deleteSync(recursive: true);
  });
}
