import 'dart:io';

import 'package:defile/src/features/file_explorer/views/widgets/preview_panel.dart';
import 'package:defile/src/rust/api/file_entry.dart' as rust;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

rust.FileEntry _file({
  String name = 'photo.jpg',
  String path = '/home/user/Pictures/Design Assets/photo.jpg',
  BigInt? size,
}) {
  return rust.FileEntry(
    name: name,
    path: path,
    isDirectory: false,
    isFile: true,
    sizeBytes: size ?? BigInt.from(14248192),
    modifiedSeconds: 0,
  );
}

Widget _host(Widget child, {double width = 320, double height = 420}) {
  return MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(width: width, height: height, child: child),
      ),
    ),
  );
}

void main() {
  testWidgets('info card shows the name, subtitle and INFO rows', (
    tester,
  ) async {
    final String home = Platform.environment['HOME'] ?? '/home/user';
    final rust.FileEntry file = _file(
      path: '$home/Pictures/Design Assets/photo.jpg',
    );

    await tester.pumpWidget(_host(PreviewInfoCard(file: file)));

    expect(find.text('photo.jpg'), findsOneWidget);
    expect(find.text('JPEG Image · 13.6 MB'), findsOneWidget);
    expect(find.text('INFORMATION'), findsOneWidget);
    expect(find.text('Kind'), findsOneWidget);
    expect(find.text('JPEG Image'), findsOneWidget);
    expect(find.text('Size'), findsOneWidget);
    expect(find.text('14,248,192 bytes (13.6 MB)'), findsOneWidget);
    expect(find.text('Where'), findsOneWidget);
    expect(find.text('~/Pictures/Design Assets'), findsOneWidget);
  });

  testWidgets('info card scrolls instead of overflowing in a short panel', (
    tester,
  ) async {
    await tester.pumpWidget(
      _host(PreviewInfoCard(file: _file()), width: 240, height: 140),
    );

    expect(tester.takeException(), isNull);
    expect(find.byType(SingleChildScrollView), findsOneWidget);
  });
}