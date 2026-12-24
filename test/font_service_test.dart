import 'package:defile/src/features/file_explorer/services/font_service.dart';
import 'package:defile/src/features/file_explorer/services/icon_theme_service.dart';
import 'package:defile/src/features/file_explorer/services/theme_service.dart';
import 'package:defile/src/features/file_explorer/views/widgets/settings_dialog.dart';
import 'package:defile/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

void main() {
  setUpAll(() async {
    await RustLib.init(
      externalLibrary: ExternalLibrary.open(
        'build/linux/x64/debug/bundle/lib/librust_lib_defile.so',
      ),
    );
  });

  tearDown(Get.reset);

  testWidgets('FontService loads the system font list and updates the theme', (
    tester,
  ) async {
    Get.put(FontService());
    final service = Get.find<FontService>();

    await tester.runAsync(service.init);

    final String originalFont = service.fontFamily.value;
    addTearDown(() => tester.runAsync(() => service.setFont(originalFont)));

    // Startup only resolves the active family; the full list is loaded
    // lazily by the Settings font picker (refreshFonts).
    expect(service.fonts, isEmpty);
    await tester.runAsync(service.refreshFonts);
    expect(service.fonts, isNotEmpty);

    await tester.runAsync(() => service.setFont('DejaVu Sans'));
    expect(service.fontFamily.value, 'DejaVu Sans');

    await tester.runAsync(() => service.setFont(''));
    expect(service.fontFamily.value, '');
  });

  testWidgets('Settings opens the font picker as a separate popup', (
    tester,
  ) async {
    Get.put(IconThemeService());
    Get.put(FontService());
    Get.put(ThemeService());

    final iconService = Get.find<IconThemeService>();
    final fontService = Get.find<FontService>();

    await tester.runAsync(iconService.init);
    await tester.runAsync(fontService.init);
    await tester.runAsync(fontService.refreshFonts);

    final String originalFont = fontService.fontFamily.value;
    addTearDown(() => tester.runAsync(() => fontService.setFont(originalFont)));

    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: Get.key,
        home: const Scaffold(body: SettingsDialog()),
      ),
    );

    expect(find.text('Appearance'), findsOneWidget);
    expect(find.text('About'), findsWidgets);

    // Default section is About. The version now comes from pubspec
    // (package_info_plus) and stays at the loading placeholder in tests,
    // so match the prefix only.
    expect(find.textContaining('Version'), findsWidgets);

    // Pindah ke section Appearance
    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();

    expect(find.text('Display font'), findsOneWidget);
    final String currentDisplay = fontService.fontFamily.value.isEmpty
        ? 'Application default'
        : fontService.fontFamily.value;
    expect(find.text(currentDisplay), findsWidgets);
    // The font list only lives in its own popup, not inline in Settings.
    expect(find.text('Scan fonts'), findsNothing);

    final Finder openFontPicker = find.byKey(
      const ValueKey<String>('open-font-picker'),
    );
    await tester.ensureVisible(openFontPicker);
    await tester.pumpAndSettle();
    await tester.tap(openFontPicker);
    await tester.pumpAndSettle();

    expect(find.byType(FontPickerDialog), findsOneWidget);
    expect(find.text('Scan fonts'), findsOneWidget);

    // Search for a font inside the popup.
    final Finder fontSearchFinder = find.descendant(
      of: find.byType(FontPickerDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(fontSearchFinder, 'Sans');
    await tester.pumpAndSettle();

    await tester.enterText(fontSearchFinder, '');
    await tester.pumpAndSettle();

    // Pick the first non-default font if any.
    if (fontService.fonts.isNotEmpty) {
      final String firstFont = fontService.fonts.first;
      final Finder target = find.descendant(
        of: find.byType(FontPickerDialog),
        matching: find.text(firstFont),
      );
      if (target.evaluate().isNotEmpty) {
        await tester.tap(target.first);
        await tester.pumpAndSettle();

        expect(fontService.fontFamily.value, firstFont);
        expect(find.byType(FontPickerDialog), findsNothing);
      }
    }

    // Reopen the popup and reset back to the application default.
    await tester.ensureVisible(openFontPicker);
    await tester.pumpAndSettle();
    await tester.tap(openFontPicker);
    await tester.pumpAndSettle();

    final Finder defaultFontFinder = find.descendant(
      of: find.byType(FontPickerDialog),
      matching: find.text('Application default'),
    );
    await tester.ensureVisible(defaultFontFinder);
    await tester.pumpAndSettle();
    await tester.tap(defaultFontFinder);
    await tester.pumpAndSettle();

    expect(fontService.fontFamily.value, '');
    expect(find.byType(FontPickerDialog), findsNothing);
  });
}
