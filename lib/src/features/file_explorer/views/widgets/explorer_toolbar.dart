import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../../../theme/app_theme.dart';
import '../../controllers/explorer_tabs_controller.dart';
import '../../controllers/file_explorer_controller.dart';
import '../../services/theme_service.dart';
import '../../services/window_controls_service.dart';
import '../../utils/app_dialog_route.dart';
import 'context_menu.dart';
import 'explorer_scope.dart';
import 'hover_region.dart';
import 'settings_dialog.dart';
import 'sort_menu.dart';

class ExplorerToolbar extends StatefulWidget {
  const ExplorerToolbar({super.key, this.compact = false});

  /// Slim mode for split panes: global controls (sidebar, split, preview and
  /// settings) live in the shared top bar instead.
  final bool compact;

  @override
  State<ExplorerToolbar> createState() => _ExplorerToolbarState();
}

class _ExplorerToolbarState extends State<ExplorerToolbar> {
  final TextEditingController _searchController = TextEditingController();

  /// Keeps the text field's content aligned with the controller's search
  /// query, so keyboard-driven resets (`Esc`/`/`) also clear the field.
  Worker? _querySync;

  FileExplorerController get controller => ExplorerScope.of(context);

  @override
  void dispose() {
    _querySync?.dispose();
    _searchController.dispose();
    super.dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final String currentQuery = controller.searchQuery.value;
    if (_searchController.text != currentQuery) {
      _searchController.text = currentQuery;
      _searchController.selection = TextSelection.collapsed(
        offset: currentQuery.length,
      );
    }
    _querySync?.dispose();
    _querySync = ever<String>(controller.searchQuery, (value) {
      if (_searchController.text == value) return;
      _searchController.text = value;
      _searchController.selection = TextSelection.collapsed(
        offset: value.length,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 40,
      decoration: BoxDecoration(
        color: context.colors.surface,
        border: Border(bottom: BorderSide(color: context.colors.divider)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          if (!widget.compact)
            Obx(
              () => _ToolbarIconButton(
                icon: CupertinoIcons.sidebar_right,
                tooltip: controller.showSidebar.value
                    ? 'Collapse sidebar'
                    : 'Expand sidebar',
                active: controller.showSidebar.value,
                onTap: controller.toggleSidebar,
              ),
            ),
          Obx(
            () => _ToolbarIconButton(
              icon: CupertinoIcons.arrow_left,
              tooltip: 'Back',
              onTap: controller.pathHistory.isEmpty ? null : controller.goBack,
            ),
          ),
          Obx(
            () => _ToolbarIconButton(
              icon: CupertinoIcons.arrow_right,
              tooltip: 'Forward',
              onTap: controller.forwardHistory.isEmpty
                  ? null
                  : controller.goForward,
            ),
          ),
          Obx(
            () => _ToolbarIconButton(
              icon: CupertinoIcons.arrow_turn_left_up,
              tooltip: 'Parent folder',
              onTap: controller.canGoToParent ? controller.goToParent : null,
            ),
          ),
          const SizedBox(width: 6),
          Expanded(child: _buildLocation()),
          const SizedBox(width: 6),
          Obx(
            () => _ViewModeSwitch(
              mode: controller.viewMode.value,
              onChanged: controller.setViewMode,
            ),
          ),
          const SizedBox(width: 6),
          _ToolbarIconButton(
            icon: Icons.sort,
            tooltip: 'Sort and view options',
            onTapAt: (position) => showAppContextMenu(
              context: context,
              position: position,
              entries: buildSortMenuEntries(controller),
            ),
          ),
          const SizedBox(width: 6),
          if (!widget.compact) const ExplorerSplitControls(),
          if (!widget.compact) const SizedBox(width: 6),
          Obx(() {
            if (!controller.isSearching.value) {
              return _ToolbarIconButton(
                icon: CupertinoIcons.search,
                tooltip: 'Search',
                onTap: () {
                  controller.startSearch();
                  controller.searchFocusNode.requestFocus();
                },
              );
            }

            return _SearchField(
              controller: _searchController,
              focusNode: controller.searchFocusNode,
              onChanged: controller.updateSearch,
              onClose: () {
                _searchController.clear();
                controller.stopSearch();
              },
            );
          }),
          // const SizedBox(width: 6),
          // Obx(
          //   () => _ToolbarIconButton(
          //     icon: Icons.terminal,
          //     tooltip: 'Open terminal in this folder',
          //     onTap: controller.location.value == ExplorerLocation.directory
          //         ? controller.openTerminal
          //         : null,
          //   ),
          // ),
          Obx(() {
            final themeService = Get.find<ThemeService>();
            final bool compact = widget.compact;
            // Per-pane preview in split view; the global toggle otherwise.
            final bool active = compact
                ? controller.panePreviewEnabled.value
                : themeService.previewEnabled.value;

            return _ToolbarIconButton(
              icon: active ? CupertinoIcons.book_solid : CupertinoIcons.book,
              tooltip: active
                  ? (compact
                        ? "Hide this pane's preview"
                        : 'Hide preview (Space)')
                  : (compact
                        ? "Show this pane's preview"
                        : 'Show preview (Space)'),
              active: active,
              onTap: compact
                  ? () => controller.panePreviewEnabled.value =
                        !controller.panePreviewEnabled.value
                  : () => themeService.setPreviewEnabled(
                      !themeService.previewEnabled.value,
                    ),
            );
          }),
          if (!widget.compact)
            _ToolbarIconButton(
              icon: Icons.settings_outlined,
              tooltip: 'Settings',
              onTap: () => showAppDialog(
                builder: (BuildContext _) => const SettingsDialog(),
              ),
            ),
          if (!widget.compact) const _WindowControls(),
        ],
      ),
    );
  }

  Widget _buildLocation() {
    return Obx(() {
      if (controller.location.value != ExplorerLocation.directory) {
        final bool recent =
            controller.location.value == ExplorerLocation.recent;

        return Row(
          children: [
            Icon(
              recent ? Icons.schedule : Icons.delete_outline,
              size: 14,
              color: context.colors.textSecondary,
            ),
            const SizedBox(width: 8),
            Text(
              recent ? 'Recents' : 'Trash',
              style: TextStyle(
                fontSize: 12.5,
                color: context.colors.textPrimary,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        );
      }

      final List<String> breadcrumbs = controller.breadcrumbs;

      if (controller.isEditingPath.value) {
        return _PathEditor(controller: controller);
      }

      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (int index = 0; index < breadcrumbs.length; index++)
              _Breadcrumb(
                label: controller.crumbLabel(breadcrumbs[index]),
                isHome: breadcrumbs[index] == controller.homePath.value,
                isLast: index == breadcrumbs.length - 1,
                onTap: () => controller.navigateTo(breadcrumbs[index]),
              ),
          ],
        ),
      );
    });
  }
}

class _Breadcrumb extends StatelessWidget {
  const _Breadcrumb({
    required this.label,
    required this.isHome,
    required this.isLast,
    required this.onTap,
  });

  final String label;
  final bool isHome;
  final bool isLast;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isHome)
          Padding(
            padding: EdgeInsets.only(right: 6),
            child: Icon(
              CupertinoIcons.home,
              size: 14,
              color: context.colors.textSecondary,
            ),
          ),
        MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            onTap: isLast ? null : onTap,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                color: isLast
                    ? context.colors.textPrimary
                    : context.colors.textSecondary,
              ),
            ),
          ),
        ),
        if (!isLast)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 7),
            child: Text(
              '/',
              style: TextStyle(fontSize: 12, color: context.colors.textFaint),
            ),
          ),
      ],
    );
  }
}

class _PathEditor extends StatefulWidget {
  const _PathEditor({required this.controller});

  final FileExplorerController controller;

  @override
  State<_PathEditor> createState() => _PathEditorState();
}

/// Type-a-path field shown in place of the breadcrumbs while `Ctrl+L` is
/// active. Enter navigates, `Esc` returns to the breadcrumb view.
class _PathEditorState extends State<_PathEditor> {
  late final TextEditingController _text = TextEditingController(
    text: widget.controller.currentPath.value,
  );
  final FocusNode _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _focusNode.onKeyEvent = (node, event) {
      if (event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.escape) {
        widget.controller.cancelPathEdit();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    };

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focusNode.requestFocus();
      _text.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _text.text.length,
      );
    });
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 26,
      padding: const EdgeInsets.only(left: 8, right: 4),
      decoration: BoxDecoration(
        color: context.colors.window,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: context.colors.selectionBorder),
      ),
      child: Row(
        children: [
          Icon(
            Icons.subdirectory_arrow_right,
            size: 14,
            color: context.colors.textFaint,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: TextField(
              controller: _text,
              focusNode: _focusNode,
              autofocus: true,
              onSubmitted: widget.controller.submitPathEdit,
              cursorHeight: 13,
              style: TextStyle(fontSize: 12, color: context.colors.textPrimary),
              decoration: InputDecoration(
                isDense: true,
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                hintText: 'Type a path and press Enter',
                hintStyle: TextStyle(
                  fontSize: 12,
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

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    required this.onClose,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 190,
      height: 26,
      padding: const EdgeInsets.only(left: 8, right: 4),
      decoration: BoxDecoration(
        color: context.colors.window,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: context.colors.selectionBorder),
      ),
      child: Row(
        children: [
          Icon(Icons.search, size: 13, color: context.colors.textFaint),
          const SizedBox(width: 6),
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: focusNode,
              autofocus: true,
              onChanged: onChanged,
              cursorHeight: 13,
              style: TextStyle(fontSize: 12, color: context.colors.textPrimary),
              decoration: InputDecoration(
                isDense: true,
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: EdgeInsets.zero,
                hintText: 'Search items...',
                hintStyle: TextStyle(
                  fontSize: 12,
                  color: context.colors.textFaint,
                ),
              ),
            ),
          ),
          InkWell(
            onTap: onClose,
            borderRadius: BorderRadius.circular(4),
            child: Padding(
              padding: EdgeInsets.all(3),
              child: Icon(
                Icons.close,
                size: 13,
                color: context.colors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ViewModeSwitch extends StatelessWidget {
  const _ViewModeSwitch({required this.mode, required this.onChanged});

  final ExplorerViewMode mode;
  final ValueChanged<ExplorerViewMode> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: context.colors.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _segment(
            context,
            ExplorerViewMode.grid,
            CupertinoIcons.rectangle_grid_3x2_fill,
            'Grid',
          ),
          _segment(
            context,
            ExplorerViewMode.list,
            CupertinoIcons.list_number,
            'List',
          ),
          _segment(
            context,
            ExplorerViewMode.compact,
            CupertinoIcons.rectangle_grid_1x2_fill,
            'Compact',
          ),
          _segment(
            context,
            ExplorerViewMode.columns,
            CupertinoIcons.rectangle_split_3x1,
            'Columns',
          ),
        ],
      ),
    );
  }

  Widget _segment(
    BuildContext context,
    ExplorerViewMode value,
    IconData icon,
    String tooltip,
  ) {
    final bool active = mode == value;

    return Tooltip(
      message: tooltip,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          onTap: () => onChanged(value),
          child: Container(
            width: 27,
            height: 23,
            decoration: BoxDecoration(
              color: active ? context.colors.accent : Colors.transparent,
              borderRadius: BorderRadius.circular(5),
            ),
            child: Icon(
              icon,
              size: 14,
              color: active
                  ? context.colors.accentContent
                  : context.colors.textSecondary,
            ),
          ),
        ),
      ),
    );
  }
}

/// Custom window controls pinned to the top-right of the shared title bar,
/// right after Settings. Each control can be hidden from Settings → Interface.
class _WindowControls extends StatelessWidget {
  const _WindowControls();

  @override
  Widget build(BuildContext context) {
    final WindowControlsService controls =
        Get.isRegistered<WindowControlsService>()
        ? Get.find<WindowControlsService>()
        : Get.put<WindowControlsService>(WindowControlsService());

    return Obx(() {
      final bool showMinimize = controls.showMinimize.value;
      final bool showClose = controls.showClose.value;

      if (!showMinimize && !showClose) {
        return const SizedBox.shrink();
      }

      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(width: 6),
          if (showMinimize)
            _ToolbarIconButton(
              icon: CupertinoIcons.minus,
              tooltip: 'Minimize',
              onTap: controls.minimizeWindow,
            ),
          if (showClose)
            _ToolbarIconButton(
              icon: CupertinoIcons.xmark,
              tooltip: 'Close window',
              danger: true,
              onTap: controls.closeWindow,
            ),
        ],
      );
    });
  }
}

class _ToolbarIconButton extends StatelessWidget {
  const _ToolbarIconButton({
    required this.icon,
    required this.tooltip,
    this.onTap,
    this.onSecondaryTap,
    this.onTapAt,
    this.active = false,
    this.danger = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final ValueChanged<Offset>? onSecondaryTap;

  /// Opens a menu anchored to the button. Takes precedence over [onTap].
  final ValueChanged<Offset>? onTapAt;
  final bool active;

  /// Paints a destructive hover state (red fill, white glyph). Used by the
  /// window close control.
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final bool enabled = onTap != null || onTapAt != null;

    return Tooltip(
      message: tooltip,
      child: HoverRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        builder: (context, hovered) {
          final Color background = active
              ? context.colors.selection
              : hovered && enabled
              ? (danger ? context.colors.danger : context.colors.hover)
              : Colors.transparent;
          final Color foreground = !enabled
              ? context.colors.textFaint.withValues(alpha: 0.45)
              : danger && hovered
              ? Colors.white
              : active
              ? context.colors.textPrimary
              : context.colors.textSecondary;

          return GestureDetector(
            onTap: onTap,
            onTapDown: onTapAt != null
                ? (details) {
                    final RenderBox box =
                        context.findRenderObject()! as RenderBox;
                    onTapAt!(
                      box.localToGlobal(box.size.bottomLeft(Offset.zero)),
                    );
                  }
                : null,
            onSecondaryTapDown: onSecondaryTap != null
                ? (details) => onSecondaryTap!(details.globalPosition)
                : null,
            child: Container(
              width: 27,
              height: 26,
              margin: const EdgeInsets.symmetric(horizontal: 1),
              decoration: BoxDecoration(
                color: background,
                borderRadius: BorderRadius.circular(5),
              ),
              child: Icon(icon, size: 17, color: foreground),
            ),
          );
        },
      ),
    );
  }
}

/// The two explicit split toggles: [side by side] and [stacked]. Clicking the
/// one that is already active leaves split view. A right-click opens the
/// split action menu (swap, reset, leave).
class ExplorerSplitControls extends StatelessWidget {
  const ExplorerSplitControls({super.key});

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final ExplorerTabsController tabs = Get.find<ExplorerTabsController>();
      final ExplorerSplitMode mode = tabs.splitMode.value;

      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _ToolbarIconButton(
            icon: Icons.view_column_outlined,
            tooltip: mode == ExplorerSplitMode.horizontal
                ? 'Leave side-by-side split'
                : 'Split side by side',
            active: mode == ExplorerSplitMode.horizontal,
            onTap: () => tabs.setSplitMode(
              mode == ExplorerSplitMode.horizontal
                  ? ExplorerSplitMode.none
                  : ExplorerSplitMode.horizontal,
            ),
            onSecondaryTap: (position) =>
                _showSplitMenu(context, tabs, position),
          ),
          _ToolbarIconButton(
            icon: Icons.table_rows_outlined,
            tooltip: mode == ExplorerSplitMode.vertical
                ? 'Leave stacked split'
                : 'Split stacked',
            active: mode == ExplorerSplitMode.vertical,
            onTap: () => tabs.setSplitMode(
              mode == ExplorerSplitMode.vertical
                  ? ExplorerSplitMode.none
                  : ExplorerSplitMode.vertical,
            ),
            onSecondaryTap: (position) =>
                _showSplitMenu(context, tabs, position),
          ),
        ],
      );
    });
  }
}

void _showSplitMenu(
  BuildContext context,
  ExplorerTabsController tabs,
  Offset position,
) {
  showAppContextMenu(
    context: context,
    position: position,
    entries: [
      ContextMenuActionEntry(
        ContextMenuAction(
          icon: Icons.view_column_outlined,
          label: 'Side by side',
          checked: tabs.splitMode.value == ExplorerSplitMode.horizontal,
          onSelected: () => tabs.setSplitMode(ExplorerSplitMode.horizontal),
        ),
      ),
      ContextMenuActionEntry(
        ContextMenuAction(
          icon: Icons.table_rows_outlined,
          label: 'Stacked',
          checked: tabs.splitMode.value == ExplorerSplitMode.vertical,
          onSelected: () => tabs.setSplitMode(ExplorerSplitMode.vertical),
        ),
      ),
      if (tabs.isSplit) ...[
        ContextMenuSeparator(),
        ContextMenuActionEntry(
          ContextMenuAction(
            icon: Icons.swap_horiz,
            label: 'Swap Panes',
            onSelected: tabs.swapPanes,
          ),
        ),
        ContextMenuActionEntry(
          ContextMenuAction(
            icon: Icons.vertical_align_center,
            label: 'Reset Size (50/50)',
            onSelected: tabs.resetSplitRatio,
          ),
        ),
        ContextMenuSeparator(),
        ContextMenuActionEntry(
          ContextMenuAction(
            icon: Icons.close,
            label: 'Leave Split View',
            onSelected: tabs.exitSplit,
          ),
        ),
      ],
    ],
  );
}

/// Shared top bar shown above the tab strip while split view is active. It
/// carries the controls that only make sense once per window: sidebar
/// toggle, the split controls, the preview toggle and settings.
class ExplorerSplitTopBar extends StatelessWidget {
  const ExplorerSplitTopBar({super.key});

  @override
  Widget build(BuildContext context) {
    final FileExplorerController controller = ExplorerScope.of(context);

    return Container(
      height: 36,
      decoration: BoxDecoration(
        color: context.colors.surface,
        border: Border(bottom: BorderSide(color: context.colors.divider)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          Obx(
            () => _ToolbarIconButton(
              icon: CupertinoIcons.sidebar_right,
              tooltip: controller.showSidebar.value
                  ? 'Collapse sidebar'
                  : 'Expand sidebar',
              active: controller.showSidebar.value,
              onTap: controller.toggleSidebar,
            ),
          ),
          const Spacer(),
          const ExplorerSplitControls(),
          const SizedBox(width: 6),
          _ToolbarIconButton(
            icon: Icons.settings_outlined,
            tooltip: 'Settings',
            onTap: () => showAppDialog(
              builder: (BuildContext _) => const SettingsDialog(),
            ),
          ),
          const _WindowControls(),
        ],
      ),
    );
  }
}
