import 'dart:async';

import 'package:defile/src/rust/api/appearance.dart' as rust;
import 'package:defile/src/rust/api/system.dart' as rust_system;
import 'package:defile/src/theme/theme_palette.dart';
import 'package:get/get.dart';

/// Owns the selected base color theme and accent color, persists them, and
/// applies the resulting [AppThemeColors] + [ThemeData] to the running app.
class ThemeService extends GetxService {
  static const String _animationsKey = 'smooth-animations';
  static const String _previewEnabledKey = 'preview-enabled';
  static const String _showDriveUsageKey = 'show-drive-usage';
  static const String _confirmTrashKey = 'confirm-trash';

  final RxString baseThemeId = AppPalettes.defile.id.obs;
  final RxString accentId = AppAccents.amber.id.obs;
  final RxDouble uiScale = 1.0.obs;

  final RxBool animationsEnabled = true.obs;
  final RxBool previewEnabled = false.obs;
  final RxBool showDriveUsage = true.obs;
  final RxBool confirmTrash = false.obs;
  final RxDouble previewWidth = 320.0.obs;

  /// Height of the bottom preview strip used in vertical split view.
  final RxDouble previewHeight = 170.0.obs;

  /// Expanded sidebar width, adjustable by dragging its right edge. In-memory
  /// like the other window-level sizes, so it resets to the default on
  /// restart instead of touching the settings store.
  final RxDouble sidebarWidth = defaultSidebarWidth.obs;

  Duration get animationDuration => animationsEnabled.value
      ? const Duration(milliseconds: 200)
      : Duration.zero;

  static const double minScale = 0.75;
  static const double maxScale = 1.5;

  static const double defaultSidebarWidth = 178;
  static const double minSidebarWidth = 140;
  static const double maxSidebarWidth = 340;

  /// Nudges the sidebar width by [delta] pixels, clamped to the sane range.
  void adjustSidebarWidth(double delta) {
    sidebarWidth.value = (sidebarWidth.value + delta).clamp(
      minSidebarWidth,
      maxSidebarWidth,
    );
  }

  void resetSidebarWidth() => sidebarWidth.value = defaultSidebarWidth;

  ThemePalette get palette => AppPalettes.byId(baseThemeId.value);
  AccentPreset get accent => AppAccents.byId(accentId.value);

  Future<void> init() async {
    await Future.wait(<Future<void>>[
      () async {
        try {
          final String storedTheme = await rust.getBaseTheme();
          if (AppPalettes.all.any((palette) => palette.id == storedTheme)) {
            baseThemeId.value = storedTheme;
          }
        } catch (_) {}
      }(),
      () async {
        try {
          final String storedAccent = await rust.getAccentColor();
          if (AppAccents.all.any((accent) => accent.id == storedAccent)) {
            accentId.value = storedAccent;
          }
        } catch (_) {}
      }(),
      () async {
        try {
          final double storedScale = await rust.getUiScale();
          if (storedScale.isFinite && storedScale > 0) {
            uiScale.value = storedScale.clamp(minScale, maxScale);
          }
        } catch (_) {}
      }(),
      _loadBoolSetting(_animationsKey, animationsEnabled),
      _loadBoolSetting(_previewEnabledKey, previewEnabled),
      _loadBoolSetting(_showDriveUsageKey, showDriveUsage),
      _loadBoolSetting(_confirmTrashKey, confirmTrash),
    ]);
  }

  Future<void> _loadBoolSetting(String key, RxBool target) async {
    try {
      final String raw = await rust_system.getViewSetting(key: key);
      if (raw.isNotEmpty) target.value = raw == 'true';
    } catch (_) {}
  }

  Future<void> _persistBoolSetting(String key, bool value) async {
    try {
      await rust_system.setViewSetting(key: key, value: '$value');
    } catch (_) {}
  }

  void setAnimationsEnabled(bool value) {
    if (animationsEnabled.value == value) return;
    animationsEnabled.value = value;
    unawaited(_persistBoolSetting(_animationsKey, value));
  }

  void setPreviewEnabled(bool value) {
    if (previewEnabled.value == value) return;
    previewEnabled.value = value;
    unawaited(_persistBoolSetting(_previewEnabledKey, value));
  }

  void setShowDriveUsage(bool value) {
    if (showDriveUsage.value == value) return;
    showDriveUsage.value = value;
    unawaited(_persistBoolSetting(_showDriveUsageKey, value));
  }

  void setConfirmTrash(bool value) {
    if (confirmTrash.value == value) return;
    confirmTrash.value = value;
    unawaited(_persistBoolSetting(_confirmTrashKey, value));
  }

  Future<void> setBaseTheme(String id) async {
    baseThemeId.value = id;

    try {
      await rust.setBaseTheme(name: id);
    } catch (_) {}
  }

  Future<void> setAccent(String id) async {
    accentId.value = id;

    try {
      await rust.setAccentColor(name: id);
    } catch (_) {}
  }

  void setUiScale(double value) {
    uiScale.value = double.parse(
      value.clamp(minScale, maxScale).toStringAsFixed(2),
    );

    try {
      rust.setUiScale(scale: uiScale.value);
    } catch (_) {}
  }
}
