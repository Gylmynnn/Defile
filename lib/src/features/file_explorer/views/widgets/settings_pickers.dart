part of 'settings_dialog.dart';

/// Shared search box for the font and icon-theme picker popups.
class _PickerSearchField extends StatelessWidget {
  const _PickerSearchField({
    required this.controller,
    required this.hintText,
    required this.showClear,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final String hintText;
  final bool showClear;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 32,
      padding: const EdgeInsets.symmetric(horizontal: 9),
      decoration: BoxDecoration(
        color: context.colors.input,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: context.colors.cardBorder),
      ),
      child: Row(
        children: [
          Icon(Icons.search, size: 14, color: context.colors.textFaint),
          const SizedBox(width: 7),
          Expanded(
            child: TextField(
              controller: controller,
              onChanged: onChanged,
              cursorHeight: 13,
              cursorColor: context.colors.accent,
              style: TextStyle(fontSize: 12, color: context.colors.textPrimary),
              decoration: InputDecoration(
                isDense: true,
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                hintText: hintText,
                hintStyle: TextStyle(
                  fontSize: 12,
                  color: context.colors.textFaint,
                ),
              ),
            ),
          ),
          if (showClear)
            GestureDetector(
              onTap: () {
                controller.clear();
                onClear();
              },
              child: MouseRegion(
                cursor: SystemMouseCursors.click,
                child: Padding(
                  padding: const EdgeInsets.all(2),
                  child: Icon(
                    Icons.close,
                    size: 13,
                    color: context.colors.textFaint,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Standalone font chooser popup. Opened from Appearance so the main Settings
/// dialog stays short and never builds the (potentially huge) font list until
/// the user actually asks for it.
class FontPickerDialog extends StatefulWidget {
  const FontPickerDialog({super.key});

  @override
  State<FontPickerDialog> createState() => _FontPickerDialogState();
}

class _FontPickerDialogState extends State<FontPickerDialog> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  FontService get _fontService => Get.find<FontService>();

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (_fontService.fonts.isEmpty && !_fontService.isLoading.value) {
        _fontService.refreshFonts();
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _selectFont(String fontName) async {
    // The service updates its Rx state synchronously; close the picker right
    // away and let the persistence call finish in the background.
    final Future<void> pending = _fontService.setFont(fontName);
    if (!mounted) return;

    showAppToast(
      title: 'Font changed',
      message: fontName.isEmpty ? 'Application default' : fontName,
      variant: AppToastVariant.success,
    );
    Navigator.of(context).pop();
    await pending;
  }

  Widget _buildList() {
    final String selected = _fontService.fontFamily.value;
    final List<String> filtered = <String>[
      '',
      for (final String font in _fontService.fonts)
        if (_query.isEmpty || font.toLowerCase().contains(_query)) font,
    ];

    if (_fontService.isLoading.value && _fontService.fonts.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }

    return ListView.builder(
      // Build rows ahead of the viewport so hover/font previews resolve before
      // they slide into view; otherwise scrolling pops content in.
      scrollCacheExtent: const ScrollCacheExtent.pixels(400),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      itemCount: filtered.length,
      itemBuilder: (context, index) {
        final String fontName = filtered[index];
        return _CustomFontRow(
          fontName: fontName,
          isDefault: fontName.isEmpty,
          selected: fontName == selected,
          onTap: () => _selectFont(fontName),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final double listHeight = (MediaQuery.sizeOf(context).height - 170).clamp(
      220.0,
      500.0,
    );

    return AppDialog(
      title: 'Display font',
      width: 460,
      content: SizedBox(
        height: listHeight,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Obx(() {
                      final String current = _fontService.fontFamily.value;
                      return Text(
                        current.isEmpty
                            ? 'Current: Application default'
                            : 'Current: $current',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: context.colors.textSecondary,
                        ),
                      );
                    }),
                  ),
                  const SizedBox(width: 10),
                  Obx(
                    () => _CustomButton(
                      label: _fontService.isLoading.value
                          ? 'Scanning...'
                          : 'Scan fonts',
                      onTap: _fontService.isLoading.value
                          ? () {}
                          : _fontService.refreshFonts,
                    ),
                  ),
                ],
              ),
            ),
            Container(height: 1, color: context.colors.divider),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              child: _PickerSearchField(
                controller: _searchController,
                hintText: 'Search fonts...',
                showClear: _query.isNotEmpty,
                onChanged: (String val) =>
                    setState(() => _query = val.trim().toLowerCase()),
                onClear: () => setState(() => _query = ''),
              ),
            ),
            Expanded(child: Obx(() => _buildList())),
          ],
        ),
      ),
    );
  }
}

/// Standalone icon-theme chooser popup. Mirrors [FontPickerDialog]: the theme
/// list and its icon previews are built only while this popup is open.
class IconThemePickerDialog extends StatefulWidget {
  const IconThemePickerDialog({super.key});

  @override
  State<IconThemePickerDialog> createState() => _IconThemePickerDialogState();
}

class _IconThemePickerDialogState extends State<IconThemePickerDialog> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  bool _scanning = false;

  IconThemeService get _iconService => Get.find<IconThemeService>();

  @override
  void initState() {
    super.initState();
    Future.microtask(() {
      if (_iconService.themes.isEmpty) _refreshThemes();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _refreshThemes() async {
    if (_scanning) return;
    if (mounted) setState(() => _scanning = true);
    await _iconService.refreshThemes();
    if (mounted) setState(() => _scanning = false);
  }

  Future<void> _selectTheme(String name) async {
    final Future<void> pending = _iconService.setTheme(name);
    if (!mounted) return;

    showAppToast(
      title: 'Icon theme changed',
      message: name.isEmpty ? 'Application default' : name,
      variant: AppToastVariant.success,
    );
    Navigator.of(context).pop();
    await pending;
  }

  Widget _buildList() {
    final String selected = _iconService.themeName.value;
    final List<_ThemeChoice> choices = <_ThemeChoice>[
      _ThemeChoice(name: '', path: null),
      for (final theme in _iconService.themes)
        if (_query.isEmpty || theme.name.toLowerCase().contains(_query))
          _ThemeChoice(name: theme.name, path: theme.path),
    ];

    if (_iconService.themes.isEmpty) {
      if (_scanning) {
        return const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          ),
        );
      }
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Text(
            'No installed icon themes found.',
            style: TextStyle(fontSize: 12, color: context.colors.textSecondary),
          ),
        ),
      );
    }

    return ListView.builder(
      // Pre-build theme rows so their (async) icon previews resolve before
      // they become visible while scrolling.
      scrollCacheExtent: const ScrollCacheExtent.pixels(400),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      itemCount: choices.length,
      itemBuilder: (context, index) {
        final _ThemeChoice choice = choices[index];
        return _CustomThemeRow(
          choice: choice,
          selected: choice.name == selected,
          onTap: () => _selectTheme(choice.name),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final double listHeight = (MediaQuery.sizeOf(context).height - 170).clamp(
      220.0,
      500.0,
    );

    return AppDialog(
      title: 'Icon theme',
      width: 460,
      content: SizedBox(
        height: listHeight,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Obx(() {
                      final String current = _iconService.themeName.value;
                      return Text(
                        current.isEmpty
                            ? 'Current: Application default'
                            : 'Current: $current',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12,
                          color: context.colors.textSecondary,
                        ),
                      );
                    }),
                  ),
                  const SizedBox(width: 10),
                  _CustomButton(
                    label: _scanning ? 'Scanning...' : 'Scan themes',
                    onTap: _scanning ? () {} : _refreshThemes,
                  ),
                ],
              ),
            ),
            Container(height: 1, color: context.colors.divider),
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
              child: _PickerSearchField(
                controller: _searchController,
                hintText: 'Search icon themes...',
                showClear: _query.isNotEmpty,
                onChanged: (String val) =>
                    setState(() => _query = val.trim().toLowerCase()),
                onClear: () => setState(() => _query = ''),
              ),
            ),
            Expanded(child: Obx(() => _buildList())),
          ],
        ),
      ),
    );
  }
}
