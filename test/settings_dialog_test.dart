import 'package:defile/src/features/file_explorer/controllers/file_explorer_controller.dart';
import 'package:defile/src/features/file_explorer/services/file_system_service.dart';
import 'package:defile/src/features/file_explorer/services/font_service.dart';
import 'package:defile/src/features/file_explorer/services/icon_theme_service.dart';
import 'package:defile/src/features/file_explorer/services/theme_service.dart';
import 'package:defile/src/features/file_explorer/views/widgets/settings_dialog.dart';
import 'package:defile/src/rust/api/file_entry.dart' as rust;
import 'package:defile/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

class _EmptyFs extends FileSystemService {
  @override
  Future<List<rust.FileEntry>> listDirectory(String path) async =>
      const <rust.FileEntry>[];
}

/// Keeps the icon picker test offline: opening the popup must not scan the
/// system for icon themes in the fake-async test zone.
class _TestIconThemeService extends IconThemeService {
  @override
  Future<void> refreshThemes() async {}
}

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(
        'build/linux/x64/debug/bundle/lib/librust_lib_defile.so',
      ),
    );
  });

  tearDown(Get.reset);

  testWidgets(
    'SettingsDialog Defile layout renders matching sections and items',
    (tester) async {
      Get.put(IconThemeService());
      Get.put(FontService());
      Get.put(ThemeService());

      final iconService = Get.find<IconThemeService>();
      final fontService = Get.find<FontService>();

      await tester.runAsync(iconService.init);
      await tester.runAsync(fontService.init);

      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SettingsDialog())),
      );

      // Sidebar Category Headers & menu items (appear both as item under Options and as section header)
      expect(find.text('Options'), findsOneWidget);

      // Sidebar items
      expect(find.text('Appearance'), findsOneWidget);
      expect(find.text('Interface'), findsOneWidget);
      expect(find.text('Files and links'), findsOneWidget);
      expect(find.text('Hotkeys'), findsOneWidget);
      expect(find.text('About'), findsWidgets);
      // Right Content default is About. The version now comes from pubspec
      // (package_info_plus) and stays at the loading placeholder in tests,
      // so match the prefix only.
      expect(find.textContaining('Version'), findsWidgets);
      expect(find.text('Check for updates'), findsOneWidget);
      expect(find.text('Read the changelog.'), findsOneWidget);

      // Switch to Hotkeys
      await tester.tap(find.text('Hotkeys'));
      await tester.pumpAndSettle();

      expect(find.text('Keyboard Shortcuts'), findsOneWidget);
      expect(find.text('Toggle sidebar'), findsOneWidget);
      expect(find.text('Ctrl + B'), findsNothing); // Parsed into keys
      expect(find.text('Ctrl'), findsWidgets);

      // Search settings filter in sidebar
      await tester.enterText(find.byType(TextField).first, 'files');
      await tester.pumpAndSettle();

      expect(find.text('Files and links'), findsOneWidget);
      expect(find.text('About'), findsNothing);

      // Reset search
      await tester.enterText(find.byType(TextField).first, '');
      await tester.pumpAndSettle();

      expect(find.text('About'), findsWidgets);

      // Close button works
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('switching sections starts the new section at the top', (
    tester,
  ) async {
    // Use a realistic desktop surface: the settings dialog clamps to 940px
    // wide, and the test font (Ahem) is much wider than real system fonts.
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    Get.put(IconThemeService());
    Get.put(FontService());
    Get.put(ThemeService());

    // Keep the font picker from kicking off its asynchronous system scan in
    // the fake-async test zone (its spinner would never settle).
    Get.find<FontService>().fonts.assignAll(<String>['Inter']);

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SettingsDialog())),
    );

    // Appearance is the longest section, so it is guaranteed to scroll.
    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();

    final Finder contentScrollable = find
        .descendant(
          of: find.byType(SingleChildScrollView),
          matching: find.byType(Scrollable),
        )
        .first;
    tester.state<ScrollableState>(contentScrollable).position.jumpTo(320);
    await tester.pump();

    expect(
      tester.state<ScrollableState>(contentScrollable).position.pixels,
      greaterThan(0),
    );

    // Every other section is shorter; the offset must not leak across.
    for (final String label in <String>['Interface', 'Hotkeys', 'About']) {
      await tester.tap(find.text(label).first);
      await tester.pumpAndSettle();

      final Finder scrollable = find
          .descendant(
            of: find.byType(SingleChildScrollView),
            matching: find.byType(Scrollable),
          )
          .first;

      expect(
        tester.state<ScrollableState>(scrollable).position.pixels,
        0,
        reason: 'The $label section should open scrolled to the top.',
      );
    }
  });

  testWidgets('Appearance opens font and icon pickers as separate popups', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    Get.put<IconThemeService>(_TestIconThemeService());
    Get.put(FontService());
    Get.put(ThemeService());
    Get.find<FontService>().fonts.assignAll(<String>['Inter']);

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: Get.key,
        home: const Scaffold(body: SettingsDialog()),
      ),
    );

    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();

    // The long picker lists are gone from Appearance; only compact rows stay.
    expect(find.text('Scan fonts'), findsNothing);
    expect(find.text('Search fonts...'), findsNothing);
    expect(find.text('Scan themes'), findsNothing);
    expect(find.text('Search icon themes...'), findsNothing);

    final Finder iconButton = find.byKey(
      const ValueKey<String>('open-icon-theme-picker'),
    );
    final Finder fontButton = find.byKey(
      const ValueKey<String>('open-font-picker'),
    );
    expect(iconButton, findsOneWidget);
    expect(fontButton, findsOneWidget);

    await tester.tap(iconButton);
    await tester.pumpAndSettle();
    expect(find.byType(IconThemePickerDialog), findsOneWidget);
    expect(find.text('Scan themes'), findsOneWidget);
    expect(find.text('Search icon themes...'), findsOneWidget);

    await tester.tap(
      find.descendant(
        of: find.byType(IconThemePickerDialog),
        matching: find.byIcon(Icons.close),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(IconThemePickerDialog), findsNothing);

    await tester.ensureVisible(fontButton);
    await tester.pumpAndSettle();
    await tester.tap(fontButton);
    await tester.pumpAndSettle();
    expect(find.byType(FontPickerDialog), findsOneWidget);
    expect(find.text('Scan fonts'), findsOneWidget);
    expect(find.text('Search fonts...'), findsOneWidget);
  });

  testWidgets('Interface section exposes sort and hidden-file controls', (
    tester,
  ) async {
    Get.put(IconThemeService());
    Get.put(FontService());
    Get.put(ThemeService());

    final controller = Get.put(FileExplorerController(_EmptyFs()));
    await tester.runAsync(() => controller.loadDirectory('/'));

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SettingsDialog())),
    );

    await tester.tap(find.text('Interface'));
    await tester.pumpAndSettle();

    expect(find.text('Sort files by'), findsOneWidget);
    expect(find.text('Sort direction'), findsOneWidget);
    expect(find.text('Show hidden files'), findsOneWidget);

    // The section reflects (and drives) the shared controller state.
    controller.setSortField(ExplorerSortField.size);
    controller.setSortAscending(false);
    controller.toggleHiddenFiles();
    await tester.pumpAndSettle();

    expect(controller.sortField.value, ExplorerSortField.size);
    expect(controller.sortAscending.value, isFalse);
    expect(controller.showHidden.value, isFalse);
  });
}
