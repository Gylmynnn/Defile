import 'dart:async';
import 'dart:typed_data';

import 'package:defile/src/rust/api/icon_theme.dart' as rust;
import 'package:get/get.dart';

class IconThemeService extends GetxService {
  final RxString themeName = ''.obs;
  final RxList<rust.IconThemeEntry> themes = <rust.IconThemeEntry>[].obs;

  final Map<String, Future<Uint8List?>> _pending = {};
  final Map<String, Uint8List?> _resolved = {};
  int _themeGeneration = 0;

  Future<void> init() async {
    try {
      themeName.value = await rust.getIconTheme();
    } catch (_) {
      themeName.value = '';
    }
  }

  void _warmPreviews() {
    const List<String> names = ['folder', 'inode-directory'];
    for (final theme in themes.take(16)) {
      for (final size in const [18, 23, 27, 36]) {
        unawaited(iconPng(names, size, theme: theme.name));
      }
    }
  }

  Future<void> refreshThemes() async {
    try {
      themes.assignAll(await rust.listIconThemes());
    } catch (_) {
      themes.clear();
    }
    _warmPreviews();
  }

  Future<void> setTheme(String name) async {
    _themeGeneration++;
    themeName.value = name;
    _pending.clear();
    _resolved.clear();

    try {
      await rust.setIconTheme(name: name);
    } catch (_) {}
  }

  bool hasIconPng(List<String> iconNames, int pixelSize, {String? theme}) {
    final String? key = _key(iconNames, pixelSize, theme);
    return key != null && _resolved.containsKey(key);
  }

  Uint8List? cachedIconPng(
    List<String> iconNames,
    int pixelSize, {
    String? theme,
  }) {
    final String? key = _key(iconNames, pixelSize, theme);
    return key == null ? null : _resolved[key];
  }

  Future<Uint8List?> iconPng(
    List<String> iconNames,
    int pixelSize, {
    String? theme,
  }) {
    final String? key = _key(iconNames, pixelSize, theme);
    if (key == null) {
      return Future<Uint8List?>.value();
    }

    if (_resolved.containsKey(key)) {
      return Future<Uint8List?>.value(_resolved[key]);
    }

    final int generation = _themeGeneration;
    final String activeTheme = theme ?? themeName.value;

    return _pending.putIfAbsent(key, () async {
      Uint8List? bytes;

      try {
        bytes = await rust.iconPng(
          theme: activeTheme,
          iconNames: iconNames,
          size: pixelSize,
        );
      } catch (_) {
        bytes = null;
      } finally {
        _pending.remove(key);
      }

      if (theme == null && generation != _themeGeneration) {
        return bytes;
      }

      if (_resolved.length >= 128) {
        final List<String> toEvict = _resolved.keys.take(32).toList();
        for (final k in toEvict) {
          _resolved.remove(k);
        }
      }

      _resolved[key] = bytes;
      return bytes;
    });
  }

  String? _key(List<String> iconNames, int pixelSize, String? theme) {
    final String active = theme ?? themeName.value;
    if (active.isEmpty || iconNames.isEmpty) return null;

    return '$active|$pixelSize|${iconNames.join(',')}';
  }
}
