import 'dart:async';

import 'package:defile/src/rust/api/file_entry.dart' as rust;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../../theme/app_theme.dart';
import '../controllers/explorer_tabs_controller.dart';
import '../controllers/file_explorer_controller.dart';
import '../controllers/portal_pick_controller.dart';
import '../services/favorites_service.dart';
import '../services/theme_service.dart';
import '../utils/app_dialog_route.dart';
import '../utils/app_toast.dart';
import '../utils/file_types.dart';
import 'widgets/app_dialog.dart';
import 'widgets/app_sidebar.dart';
import 'widgets/context_menu.dart';
import 'widgets/directory_picker_dialog.dart';
import 'widgets/entry_transition.dart';
import 'widgets/entry_views.dart';
import 'widgets/explorer_scope.dart';
import 'widgets/explorer_status_bar.dart';
import 'widgets/explorer_tab_bar.dart';
import 'widgets/explorer_toolbar.dart';
import 'widgets/open_with_submenu.dart';
import 'widgets/portal_pick_bar.dart';
import 'widgets/preview_panel.dart';
import 'widgets/properties_dialog.dart';

part 'explorer_page_actions.dart';
part 'explorer_page_extras.dart';

/// Application shell: hosts the tab strip and renders the active tab.
///
/// Only the visible pane subtree is built, so the number of open tabs does not
/// add widget-tree or paint cost. Each tab keeps its own
/// [FileExplorerController] alive, preserving directory, history and
/// selection while switching. In split view the page scope resolves to the
/// focused pane's controller, so the shared sidebar and preview panel follow
/// whichever pane the user works in.
class FileExplorerPage extends StatelessWidget {
  const FileExplorerPage({super.key});

  bool get _inPortalMode =>
      Get.isRegistered<PortalPickController>() &&
      Get.find<PortalPickController>().queue.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final ExplorerTabsController tabs = Get.find<ExplorerTabsController>();

    void runOutsidePortal(VoidCallback action) {
      if (_inPortalMode) return;
      action();
    }

    return Scaffold(
      body: CallbackShortcuts(
        bindings: {
          // Tab management (disabled in portal chooser mode)
          const SingleActivator(LogicalKeyboardKey.keyT, control: true): () =>
              runOutsidePortal(() => tabs.addTab()),
          const SingleActivator(LogicalKeyboardKey.keyT, meta: true): () =>
              runOutsidePortal(() => tabs.addTab()),
          const SingleActivator(
            LogicalKeyboardKey.keyT,
            control: true,
            shift: true,
          ): () =>
              runOutsidePortal(() => tabs.reopenClosedTab()),
          const SingleActivator(
            LogicalKeyboardKey.keyT,
            meta: true,
            shift: true,
          ): () =>
              runOutsidePortal(() => tabs.reopenClosedTab()),
          const SingleActivator(LogicalKeyboardKey.keyW, control: true): () =>
              runOutsidePortal(tabs.closeActiveTab),
          const SingleActivator(LogicalKeyboardKey.keyW, meta: true): () =>
              runOutsidePortal(tabs.closeActiveTab),
          const SingleActivator(LogicalKeyboardKey.tab, control: true): () =>
              runOutsidePortal(() => tabs.selectRelative(1)),
          const SingleActivator(
            LogicalKeyboardKey.tab,
            control: true,
            shift: true,
          ): () =>
              runOutsidePortal(() => tabs.selectRelative(-1)),
          // Split pane management (disabled in portal chooser mode)
          const SingleActivator(LogicalKeyboardKey.f3): () =>
              runOutsidePortal(tabs.cycleSplitMode),
          const SingleActivator(
            LogicalKeyboardKey.backslash,
            control: true,
          ): () =>
              runOutsidePortal(tabs.cycleSplitMode),
          const SingleActivator(LogicalKeyboardKey.backslash, meta: true): () =>
              runOutsidePortal(tabs.cycleSplitMode),
          const SingleActivator(LogicalKeyboardKey.f6): () =>
              runOutsidePortal(tabs.togglePaneFocus),
          // Tab direct selection (1-9, disabled in portal chooser mode)
          const SingleActivator(LogicalKeyboardKey.digit1, alt: true): () =>
              runOutsidePortal(() => tabs.selectTab(0)),
          const SingleActivator(LogicalKeyboardKey.digit2, alt: true): () =>
              runOutsidePortal(() => tabs.selectTab(1)),
          const SingleActivator(LogicalKeyboardKey.digit3, alt: true): () =>
              runOutsidePortal(() => tabs.selectTab(2)),
          const SingleActivator(LogicalKeyboardKey.digit4, alt: true): () =>
              runOutsidePortal(() => tabs.selectTab(3)),
          const SingleActivator(LogicalKeyboardKey.digit5, alt: true): () =>
              runOutsidePortal(() => tabs.selectTab(4)),
          const SingleActivator(LogicalKeyboardKey.digit6, alt: true): () =>
              runOutsidePortal(() => tabs.selectTab(5)),
          const SingleActivator(LogicalKeyboardKey.digit7, alt: true): () =>
              runOutsidePortal(() => tabs.selectTab(6)),
          const SingleActivator(LogicalKeyboardKey.digit8, alt: true): () =>
              runOutsidePortal(() => tabs.selectTab(7)),
          const SingleActivator(LogicalKeyboardKey.digit9, alt: true): () =>
              runOutsidePortal(() => tabs.selectTab(tabs.tabs.length - 1)),
          const SingleActivator(LogicalKeyboardKey.digit1, meta: true): () =>
              runOutsidePortal(() => tabs.selectTab(0)),
          const SingleActivator(LogicalKeyboardKey.digit2, meta: true): () =>
              runOutsidePortal(() => tabs.selectTab(1)),
          const SingleActivator(LogicalKeyboardKey.digit3, meta: true): () =>
              runOutsidePortal(() => tabs.selectTab(2)),
          const SingleActivator(LogicalKeyboardKey.digit4, meta: true): () =>
              runOutsidePortal(() => tabs.selectTab(3)),
          const SingleActivator(LogicalKeyboardKey.digit5, meta: true): () =>
              runOutsidePortal(() => tabs.selectTab(4)),
          const SingleActivator(LogicalKeyboardKey.digit6, meta: true): () =>
              runOutsidePortal(() => tabs.selectTab(5)),
          const SingleActivator(LogicalKeyboardKey.digit7, meta: true): () =>
              runOutsidePortal(() => tabs.selectTab(6)),
          const SingleActivator(LogicalKeyboardKey.digit8, meta: true): () =>
              runOutsidePortal(() => tabs.selectTab(7)),
          const SingleActivator(LogicalKeyboardKey.digit9, meta: true): () =>
              runOutsidePortal(() => tabs.selectTab(tabs.tabs.length - 1)),
        },
        child: _LayoutHost(tabs: tabs),
      ),
    );
  }
}

/// Chooses between the single body and the split layout, and owns the split
/// exit transition: when split view is turned off, a snapshot of the split
/// layout stays mounted one beat while its second pane glides shut and the
/// shared top bar collapses — then the single body takes over. Only one
/// layout is ever mounted, so rapid toggling cannot duplicate elements.
class _LayoutHost extends StatefulWidget {
  const _LayoutHost({required this.tabs});

  final ExplorerTabsController tabs;

  @override
  State<_LayoutHost> createState() => _LayoutHostState();
}

class _LayoutHostState extends State<_LayoutHost> {
  ExplorerTab? _exitFirst;
  ExplorerTab? _exitSecond;
  ExplorerSplitMode? _exitMode;
  bool _exiting = false;
  Timer? _exitTimer;

  void _rememberSplit() {
    final ExplorerTabsController tabs = widget.tabs;
    _exitFirst = tabs.activeTab;
    _exitSecond = tabs.partnerTab;
    _exitMode = tabs.splitMode.value;
  }

  void _clearExit() {
    _exitTimer?.cancel();
    _exitTimer = null;
    _exiting = false;
    _exitFirst = null;
    _exitSecond = null;
    _exitMode = null;
  }

  void _beginExit() {
    _exiting = true;
    final Duration glide = Get.isRegistered<ThemeService>()
        ? Get.find<ThemeService>().animationDuration * 1.4
        : Duration.zero;
    _exitTimer?.cancel();
    _exitTimer = Timer(glide + const Duration(milliseconds: 50), () {
      if (mounted) setState(_clearExit);
    });
  }

  @override
  void dispose() {
    _exitTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ExplorerTabsController tabs = widget.tabs;

    // ExplorerScope must live INSIDE the Obx: it has to pick up the freshly
    // focused controller every time the active tab / pane changes, otherwise
    // the body would keep showing the controller it was first built with.
    return Obx(() {
      final FileExplorerController focused = tabs.focusedController;

      final bool portalMode =
          Get.isRegistered<PortalPickController>() &&
          Get.find<PortalPickController>().queue.isNotEmpty;

      return ExplorerScope(
        controller: focused,
        child: () {
          if (portalMode) {
            _clearExit();
            return _PortalChooserBody(
              key: ValueKey('portal:${tabs.activeTab.id}'),
            );
          }

          if (tabs.isSplit) {
            _clearExit();
            _rememberSplit();
            // Key on the MODE only: switching tabs (or the focused pane)
            // updates this layout in place — the glide should replay solely
            // when the split mode itself is toggled.
            return _SplitLayout(key: ValueKey('split:${tabs.splitMode.value}'));
          }

          if (_exitMode != null && _exitFirst != null && _exitSecond != null) {
            final Duration glide = Get.isRegistered<ThemeService>()
                ? Get.find<ThemeService>().animationDuration
                : Duration.zero;
            // Cut the exit short if animations are off or a pane's tab was
            // closed mid-glide.
            final bool alive =
                glide > Duration.zero &&
                tabs.tabs.contains(_exitFirst) &&
                tabs.tabs.contains(_exitSecond);
            if (alive) {
              if (!_exiting) {
                // First frame after leaving split: the snapshot is already
                // mounted below; start the exit clock after this frame so the
                // state machine settles once the glide finishes.
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) setState(_beginExit);
                });
              }
              return _SplitLayout(
                key: ValueKey('split-exit:$_exitMode'),
                exiting: true,
                exitFirst: _exitFirst,
                exitSecond: _exitSecond,
                exitMode: _exitMode,
              );
            }
            _clearExit();
          }

          return ExplorerBody(key: ValueKey(tabs.activeTab.id));
        }(),
      );
    });
  }
}

/// Sidebar rail shared by the single and split layouts. Slides away when the
/// current controller hides it, and can be resized by dragging its right
/// edge (double-tap the edge restores the default width).
class _SidebarRail extends StatefulWidget {
  const _SidebarRail({required this.controller, this.portalMode = false});

  final FileExplorerController controller;
  final bool portalMode;

  @override
  State<_SidebarRail> createState() => _SidebarRailState();
}

class _SidebarRailState extends State<_SidebarRail> {
  bool _resizing = false;

  FileExplorerController get controller => widget.controller;

  ThemeService? get _theme =>
      Get.isRegistered<ThemeService>() ? Get.find<ThemeService>() : null;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final ThemeService? theme = _theme;
      final Duration duration = _resizing
          ? Duration.zero
          : (theme?.animationDuration ?? Duration.zero);
      final bool expanded = controller.showSidebar.value;
      final double width = expanded
          ? (theme?.sidebarWidth.value ?? ThemeService.defaultSidebarWidth)
          : 52;

      return AnimatedContainer(
        duration: duration,
        curve: Curves.easeOutCubic,
        // Collapsing keeps an icon rail instead of hiding the sidebar
        // entirely, so quick access stays one click away.
        width: width,
        child: ClipRect(
          child: Stack(
            children: [
              AppSidebar(collapsed: !expanded, portalMode: widget.portalMode),
              if (expanded) _buildResizeHandle(theme),
            ],
          ),
        ),
      );
    });
  }

  /// Invisible strip over the sidebar's right edge. Drag resizes; double-tap
  /// resets. While active, a 1px accent line marks the edge being dragged.
  Widget _buildResizeHandle(ThemeService? theme) {
    const double handleWidth = 6;

    return Positioned(
      top: 0,
      bottom: 0,
      right: 0,
      width: handleWidth,
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeColumn,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (_) => setState(() => _resizing = true),
          onHorizontalDragUpdate: (details) =>
              theme?.adjustSidebarWidth(details.delta.dx),
          onHorizontalDragEnd: (_) => setState(() => _resizing = false),
          onHorizontalDragCancel: () => setState(() => _resizing = false),
          onDoubleTap: () => theme?.resetSidebarWidth(),
          child: Align(
            alignment: Alignment.centerRight,
            child: Container(
              width: 1,
              color: _resizing ? context.colors.accent : Colors.transparent,
            ),
          ),
        ),
      ),
    );
  }
}

/// Dedicated file-chooser dialog shell shown while a portal FileChooser
/// request is active: replaces the app's tab bar, split controls, settings,
/// window buttons, and disk status bar with a portal header and action footer.
class _PortalChooserBody extends StatelessWidget {
  const _PortalChooserBody({super.key});

  @override
  Widget build(BuildContext context) {
    final FileExplorerController controller = ExplorerScope.of(context);
    final colors = context.colors;

    return Scaffold(
      backgroundColor: colors.windowDeep,
      body: ClipRRect(
        // Slightly rounded dialog shell. The old accent outline is gone, so
        // the picker reads as a plain, quiet file chooser.
        borderRadius: BorderRadius.circular(14),
        child: Column(
          children: [
            const PortalPickHeader(),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _SidebarRail(controller: controller, portalMode: true),
                  VerticalDivider(
                    width: 1,
                    thickness: 1,
                    color: colors.divider,
                  ),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        return Row(
                          children: [
                            Expanded(
                              child: _EntryContentArea(
                                paneOwner: controller,
                                portalMode: true,
                              ),
                            ),
                            // The toolbar (and its preview button) is gone, so
                            // keep the preview pinned open in portal mode.
                            PreviewPanel(
                              availableWidth: constraints.maxWidth,
                              forceEnabled: true,
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
            const PortalPickBar(),
          ],
        ),
      ),
    );
  }
}

/// Layout for a single (unsplit) tab: toolbar, tab strip, content, status bar
/// and the preview panel to the right.
class ExplorerBody extends StatelessWidget {
  const ExplorerBody({super.key});

  @override
  Widget build(BuildContext context) {
    final FileExplorerController controller = ExplorerScope.of(context);

    return Scaffold(
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SidebarRail(controller: controller),
          VerticalDivider(
            width: 1,
            thickness: 1,
            color: context.colors.divider,
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                return Column(
                  children: [
                    // The toolbar, tab strip and status bar span the full
                    // width; the preview docks beside the content only so it
                    // never crops into them.
                    ExplorerToolbar(),
                    const ExplorerTabBar(),
                    Expanded(
                      child: Row(
                        children: [
                          Expanded(
                            child: _EntryContentArea(paneOwner: controller),
                          ),
                          PreviewPanel(availableWidth: constraints.maxWidth),
                        ],
                      ),
                    ),
                    ExplorerStatusBar(),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Vertical (stacked) or horizontal (side by side) split of the content area
/// between the active tab and its partner tab. The tab strip, sidebar and
/// preview panel stay shared above / beside the two panes.
class _SplitLayout extends StatelessWidget {
  const _SplitLayout({
    super.key,
    this.exiting = false,
    this.exitFirst,
    this.exitSecond,
    this.exitMode,
  });

  /// When true, this instance is a snapshot animating shut after split view
  /// was turned off: the second pane glides closed and the shared top bar
  /// collapses before the single body takes over.
  final bool exiting;

  /// Panes and orientation captured at exit time — the tabs controller has
  /// already undocked the partner by then, so the snapshot pins them.
  final ExplorerTab? exitFirst;
  final ExplorerTab? exitSecond;
  final ExplorerSplitMode? exitMode;

  /// Shared instances keep a stable identity across rebuilds. TweenAnimation
  /// Builder restarts from [Tween.begin] whenever it receives a different
  /// tween, so a fresh instance here would snap the glide back to its start
  /// on every parent rebuild (the topbar "pop back" glitch).
  static final Tween<double> _enterGlide = Tween<double>(begin: 0.0, end: 1.0);
  static final Tween<double> _exitGlide = Tween<double>(begin: 1.0, end: 0.0);

  @override
  Widget build(BuildContext context) {
    final ExplorerTabsController tabs = Get.find<ExplorerTabsController>();
    final ExplorerTab? partner = tabs.partnerTab;

    // Defensive: split mode without a live partner renders a single body.
    if (!exiting && partner == null) {
      return ExplorerBody(key: ValueKey(tabs.activeTab.id));
    }

    final ExplorerTab first = exiting
        ? (exitFirst ?? tabs.activeTab)
        : tabs.activeTab;
    final ExplorerTab second = exiting
        ? (exitSecond ?? tabs.activeTab)
        : partner!;
    final bool vertical = exiting
        ? (exitMode ?? ExplorerSplitMode.horizontal) ==
              ExplorerSplitMode.vertical
        : tabs.splitMode.value == ExplorerSplitMode.vertical;

    // Entrance glide: the second pane eases open from its collapsed minimum
    // to the saved ratio. Exit glide: it eases shut the same way. Real layout
    // motion — the same movement as dragging the divider — so it stays smooth
    // on this heavy widget tree (no opacity repaints).
    final Duration glide = Get.isRegistered<ThemeService>()
        ? Get.find<ThemeService>().animationDuration * 1.4
        : Duration.zero;

    Widget panes(double t) {
      return LayoutBuilder(
        builder: (context, paneConstraints) {
          final double totalDimension = vertical
              ? paneConstraints.maxHeight
              : paneConstraints.maxWidth;

          return Obx(() {
            final double ratio = tabs.splitRatio.value;
            // 0.998 keeps the second pane alive at a sliver, so the exit ends
            // flush with the single-body layout instead of a hard cut.
            final double shownRatio = 0.998 + (ratio - 0.998) * t;
            final int flex1 = exiting
                ? (shownRatio * 1000).round().clamp(2, 998)
                : (shownRatio * 1000).toInt().clamp(150, 850);
            final int flex2 = 1000 - flex1;

            final Widget firstPane = Flexible(
              flex: flex1,
              child: _SplitPane(
                tab: first,
                second: false,
                forceVertical: vertical,
              ),
            );

            final Widget divider = _PaneDivider(
              axis: vertical ? Axis.vertical : Axis.horizontal,
              onDrag: (delta) {
                if (totalDimension > 0) {
                  tabs.updateSplitRatio(delta / totalDimension);
                }
              },
              onDoubleTap: tabs.resetSplitRatio,
            );

            final Widget secondPaneContent = _SplitPane(
              tab: second,
              second: true,
              forceVertical: vertical,
            );
            final double exitSpan = ((totalDimension - 14.0) * (1.0 - ratio))
                .clamp(220.0, totalDimension.clamp(220.0, double.infinity));
            final Widget secondPane = Flexible(
              flex: flex2,
              child: exiting
                  ? ClipRect(
                      child: OverflowBox(
                        alignment: Alignment.topLeft,
                        minWidth: vertical ? null : exitSpan,
                        maxWidth: vertical ? null : exitSpan,
                        minHeight: vertical ? exitSpan : null,
                        maxHeight: vertical ? exitSpan : null,
                        child: secondPaneContent,
                      ),
                    )
                  : secondPaneContent,
            );

            // Small gutter so each pane's focus frame has room at the outer
            // edges instead of being clipped by the window / tab strip.
            return Padding(
              padding: const EdgeInsets.all(2.5),
              child: vertical
                  ? Column(children: [firstPane, divider, secondPane])
                  : Row(children: [firstPane, divider, secondPane]),
            );
          });
        },
      );
    }

    return Scaffold(
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SidebarRail(controller: ExplorerScope.of(context)),
          VerticalDivider(
            width: 1,
            thickness: 1,
            color: context.colors.divider,
          ),
          Expanded(
            child: TweenAnimationBuilder<double>(
              tween: exiting ? _exitGlide : _enterGlide,
              duration: glide,
              curve: Curves.easeOutCubic,
              builder: (context, double t, _) => Column(
                children: [
                  // Shared top bar grows in on the way in and collapses with
                  // the exit glide instead of popping.
                  ClipRect(
                    child: Align(
                      heightFactor: t.clamp(0.0, 1.0),
                      alignment: Alignment.topCenter,
                      child: const ExplorerSplitTopBar(),
                    ),
                  ),
                  const ExplorerTabBar(),
                  Expanded(child: panes(t)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One pane of the split area: its own toolbar, entry content and status bar,
/// all bound to the pane's tab controller. Shows an accent frame when focused.
class _SplitPane extends StatelessWidget {
  const _SplitPane({
    required this.tab,
    required this.second,
    this.forceVertical,
  });

  final ExplorerTab tab;
  final bool second;

  /// Pins the pane layout orientation. The exit snapshot passes the mode
  /// captured at exit time because the tabs controller has already dropped
  /// back to [ExplorerSplitMode.none] by then.
  final bool? forceVertical;

  @override
  Widget build(BuildContext context) {
    final ExplorerTabsController tabs = Get.find<ExplorerTabsController>();

    return ExplorerScope(
      controller: tab.controller,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => tabs.focusPane(second: second),
        child: Obx(() {
          final bool isFocused = tabs.splitFocusSecond.value == second;
          final bool vertical =
              forceVertical ??
              tabs.splitMode.value == ExplorerSplitMode.vertical;

          // Own preview per pane: below the content in side-by-side split,
          // beside the content in stacked split (reads better at half width
          // vs half height). The pane's toolbar and status bar stay full width
          // so the preview never crops into them.
          final Widget paneContent = _EntryContentArea(
            key: ValueKey('pane:${tab.id}'),
            paneOwner: tab.controller,
            second: second,
          );

          final Widget contentArea = vertical
              ? LayoutBuilder(
                  builder: (context, constraints) {
                    return Row(
                      children: [
                        Expanded(child: paneContent),
                        PreviewPanel(
                          availableWidth: constraints.maxWidth,
                          enabledOverride: tab.controller.panePreviewEnabled,
                        ),
                      ],
                    );
                  },
                )
              : paneContent;

          final Widget mainArea = Column(
            children: [
              ExplorerToolbar(
                key: ValueKey('toolbar:${tab.id}'),
                compact: true,
              ),
              Expanded(child: contentArea),
              if (!vertical)
                PreviewBottomPanel(
                  availableWidth: 0,
                  enabledOverride: tab.controller.panePreviewEnabled,
                ),
              ExplorerStatusBar(),
            ],
          );

          // foregroundDecoration so pane content (toolbars, status bar) can
          // never paint over the focus frame.
          return Container(
            foregroundDecoration: BoxDecoration(
              border: Border.all(
                color: isFocused
                    ? context.colors.accent.withValues(alpha: 0.38)
                    : Colors.transparent,
                width: 1.5,
              ),
            ),
            child: mainArea,
          );
        }),
      ),
    );
  }
}

/// Draggable splitter between the two split panes. [axis] is the direction
/// the panes are laid out in: stacked panes (Axis.vertical) get a horizontal divider.
class _PaneDivider extends StatefulWidget {
  const _PaneDivider({required this.axis, this.onDrag, this.onDoubleTap});

  final Axis axis;
  final ValueChanged<double>? onDrag;
  final VoidCallback? onDoubleTap;

  @override
  State<_PaneDivider> createState() => _PaneDividerState();
}

class _PaneDividerState extends State<_PaneDivider> {
  bool _hovered = false;
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    final bool isVertical = widget.axis == Axis.vertical;
    final SystemMouseCursor cursor = isVertical
        ? SystemMouseCursors.resizeRow
        : SystemMouseCursors.resizeColumn;

    final Color dividerColor = (_hovered || _dragging)
        ? context.colors.accent
        : context.colors.divider;

    final Widget line = AnimatedContainer(
      duration: const Duration(milliseconds: 100),
      color: dividerColor,
      width: isVertical ? double.infinity : 1,
      height: isVertical ? 1 : double.infinity,
    );

    return MouseRegion(
      cursor: cursor,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onDoubleTap: widget.onDoubleTap,
        onHorizontalDragStart: isVertical
            ? null
            : (_) => setState(() => _dragging = true),
        onHorizontalDragUpdate: isVertical
            ? null
            : (details) => widget.onDrag?.call(details.delta.dx),
        onHorizontalDragEnd: isVertical
            ? null
            : (_) => setState(() => _dragging = false),
        onHorizontalDragCancel: isVertical
            ? null
            : () => setState(() => _dragging = false),
        onVerticalDragStart: !isVertical
            ? null
            : (_) => setState(() => _dragging = true),
        onVerticalDragUpdate: !isVertical
            ? null
            : (details) => widget.onDrag?.call(details.delta.dy),
        onVerticalDragEnd: !isVertical
            ? null
            : (_) => setState(() => _dragging = false),
        onVerticalDragCancel: !isVertical
            ? null
            : () => setState(() => _dragging = false),
        child: Container(
          width: isVertical ? double.infinity : 9,
          height: isVertical ? 9 : double.infinity,
          color: Colors.transparent,
          alignment: Alignment.center,
          child: line,
        ),
      ),
    );
  }
}

/// The interactive entry area of one tab: view content plus the rubber band
/// selection layer and the keyboard bindings that operate on this pane. In
/// split view each pane owns an instance, and interacting with a pane moves
/// keyboard focus (and the shared preview panel) to it.
class _EntryContentArea extends StatefulWidget {
  const _EntryContentArea({
    super.key,
    required this.paneOwner,
    this.second = false,
    this.portalMode = false,
  });

  final FileExplorerController paneOwner;

  /// Whether this instance fills the second split pane.
  final bool second;

  /// Whether the content area is hosted inside the portal file chooser dialog.
  final bool portalMode;

  @override
  State<_EntryContentArea> createState() => _EntryContentState();
}

class _EntryContentState extends State<_EntryContentArea> {
  final GlobalKey _selectionLayerKey = GlobalKey();

  FileExplorerController get controller => widget.paneOwner;

  @override
  void didUpdateWidget(covariant _EntryContentArea oldWidget) {
    super.didUpdateWidget(oldWidget);

    if (oldWidget.paneOwner != widget.paneOwner) {
      // The pane was rebound to another tab; drop any in-flight band state
      // that belongs to the previous controller.
      _entryPressActive = false;
      _bandCandidate = false;
      _bandActive = false;
      _dragRects.clear();
      _bandRect.value = null;
    }
  }

  bool _entryPressActive = false;

  /// Whether the click that is currently in flight started with a selection
  /// modifier held (Ctrl/Meta/Shift), captured at pointer-down. The gesture
  /// handlers must trust this instead of re-reading the keyboard at
  /// pointer-up: the user may release Ctrl before letting go of the mouse
  /// button, and a live read would demote the Ctrl-click to a plain click
  /// and collapse the whole multi-selection.
  bool _pressWasModifier = false;

  bool _bandCandidate = false;
  bool _bandActive = false;
  Offset? _bandStart;
  Offset? _bandCurrent;
  final ValueNotifier<Rect?> _bandRect = ValueNotifier<Rect?>(null);
  Set<String> _bandBase = <String>{};
  final Map<String, Rect> _dragRects = <String, Rect>{};
  bool _bandUpdateScheduled = false;

  /// Type-ahead buffer and its reset timer (see [_handleListKey]).
  String _typeAhead = '';
  Timer? _typeAheadTimer;

  /// Latest content-area size, used to translate Up/Down and Page keys into a
  /// sensible number of items for the active view mode.
  double _viewportWidth = 0;
  double _viewportHeight = 0;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        _viewportWidth = constraints.maxWidth;
        _viewportHeight = constraints.maxHeight;
        return _buildShortcutHost(context);
      },
    );
  }

  Widget _buildShortcutHost(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter): _openSelected,
        const SingleActivator(LogicalKeyboardKey.f2): () =>
            _renameSelected(context),
        const SingleActivator(LogicalKeyboardKey.delete): _deleteSelected,
        const SingleActivator(LogicalKeyboardKey.keyC, control: true):
            _copySelected,
        const SingleActivator(LogicalKeyboardKey.keyX, control: true):
            _cutSelected,
        const SingleActivator(LogicalKeyboardKey.keyV, control: true): _paste,
        const SingleActivator(LogicalKeyboardKey.keyA, control: true):
            _selectAll,
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true): _undo,
        const SingleActivator(LogicalKeyboardKey.escape): _clearSelection,
        const SingleActivator(LogicalKeyboardKey.keyR, control: true): _refresh,
        const SingleActivator(LogicalKeyboardKey.f5): _refresh,
        const SingleActivator(LogicalKeyboardKey.f4): _openTerminal,
        const SingleActivator(LogicalKeyboardKey.keyB, control: true):
            _toggleSidebar,
        const SingleActivator(LogicalKeyboardKey.keyH, control: true):
            _toggleHiddenFiles,
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            _startSearch,
        const SingleActivator(LogicalKeyboardKey.keyL, control: true):
            _editPath,
        const SingleActivator(LogicalKeyboardKey.slash): _toggleSearch,
        const SingleActivator(LogicalKeyboardKey.delete, shift: true):
            _deleteSelectedPermanently,
        const SingleActivator(LogicalKeyboardKey.arrowUp, alt: true):
            _goToParent,
        const SingleActivator(
          LogicalKeyboardKey.keyN,
          control: true,
          shift: true,
        ): () =>
            _newFolder(context),
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): () =>
            _newFile(context),
        const SingleActivator(LogicalKeyboardKey.f6): _switchPaneFocus,
        const SingleActivator(LogicalKeyboardKey.tab): _switchPaneFocus,
        // Per-pane layout (Explorer View): Ctrl+1 = grid, 2 = list, 3 =
        // compact, 4 = columns. Tab selection moved to Alt+1..9 to free
        // these up.
        const SingleActivator(LogicalKeyboardKey.digit1, control: true): () =>
            controller.setViewMode(ExplorerViewMode.grid),
        const SingleActivator(LogicalKeyboardKey.digit2, control: true): () =>
            controller.setViewMode(ExplorerViewMode.list),
        const SingleActivator(LogicalKeyboardKey.digit3, control: true): () =>
            controller.setViewMode(ExplorerViewMode.compact),
        const SingleActivator(LogicalKeyboardKey.digit4, control: true): () =>
            controller.setViewMode(ExplorerViewMode.columns),
      },
      child: Focus(
        focusNode: controller.keyboardFocusNode,
        autofocus: !widget.second,
        onKeyEvent: _handleListKey,
        child: Stack(
          children: [
            Positioned.fill(
              child: DragTarget<List<rust.FileEntry>>(
                onWillAcceptWithDetails: (details) {
                  return controller.location.value ==
                          ExplorerLocation.directory &&
                      controller.canDropEntries(
                        details.data,
                        controller.currentPath.value,
                      );
                },
                onAcceptWithDetails: (details) {
                  _notifyPaneFocus();
                  _moveEntriesTo(details.data, controller.currentPath.value);
                },
                builder: (context, candidateData, rejectedData) {
                  final bool isHovering = candidateData.any(
                    (data) =>
                        data != null &&
                        controller.location.value ==
                            ExplorerLocation.directory &&
                        controller.canDropEntries(
                          data,
                          controller.currentPath.value,
                        ),
                  );

                  return Stack(
                    children: [
                      Positioned.fill(
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onTap: _handleBackgroundTap,
                          onSecondaryTapUp: (details) => _showBackgroundMenu(
                            context,
                            details.globalPosition,
                          ),
                          child: Obx(() => _buildContent(context)),
                        ),
                      ),
                      if (isHovering)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: Container(
                              decoration: BoxDecoration(
                                color: context.colors.selection.withValues(
                                  alpha: 0.18,
                                ),
                                border: Border.all(
                                  color: context.colors.accent,
                                  width: 2,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
            Positioned.fill(
              child: Listener(
                key: _selectionLayerKey,
                behavior: HitTestBehavior.translucent,
                onPointerDown: _handleBandDown,
                onPointerMove: _handleBandMove,
                onPointerUp: _handleBandUp,
                onPointerCancel: _handleBandUp,
                child: IgnorePointer(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: _SelectionBandPainter(_bandRect, context.colors),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  bool get _keyboardBlocked =>
      controller.isSearching.value || controller.isEditingPath.value;

  @override
  void dispose() {
    _typeAheadTimer?.cancel();
    _bandRect.dispose();
    super.dispose();
  }

  /// Moves keyboard focus (and the shared preview panel) to this pane when
  /// the user works in it.
  void _notifyPaneFocus() {
    if (!Get.isRegistered<ExplorerTabsController>()) return;

    final ExplorerTabsController tabs = Get.find<ExplorerTabsController>();
    if (!tabs.isSplit) return;

    tabs.focusPane(second: widget.second);
  }

  void _switchPaneFocus() {
    if (!Get.isRegistered<ExplorerTabsController>()) return;

    final ExplorerTabsController tabs = Get.find<ExplorerTabsController>();
    if (!tabs.isSplit) return;

    tabs.focusPane(second: !widget.second);
  }

  void _handleBackgroundTap() {
    _notifyPaneFocus();
    controller.clearSelection();
    _restoreSearchFocus();
  }

  /// Keeps the search field focused while a search is active: pointer
  /// interaction with the pane (tap, band select, open) would otherwise move
  /// keyboard focus to the list, leaving search mode active but untypable.
  void _restoreSearchFocus() {
    if (controller.isSearching.value) {
      controller.searchFocusNode.requestFocus();
    }
  }

  void _handleBandDown(PointerDownEvent event) {
    if (event.buttons != kPrimaryButton) return;

    _notifyPaneFocus();
    _restoreSearchFocus();
    _bandCandidate = true;
    _bandStart = event.localPosition;
    _bandCurrent = event.localPosition;
  }

  void _handleBandMove(PointerMoveEvent event) {
    if (!_bandCandidate || _bandStart == null) return;

    if (_entryPressActive) {
      _bandCandidate = false;
      return;
    }

    _bandCurrent = event.localPosition;

    if (!_bandActive && (_bandCurrent! - _bandStart!).distance < 4) return;

    if (!_bandActive) {
      _bandActive = true;
      _dragRects.clear();

      final HardwareKeyboard keyboard = HardwareKeyboard.instance;
      _bandBase = keyboard.isControlPressed || keyboard.isMetaPressed
          ? controller.selection.map((entry) => entry.path).toSet()
          : <String>{};

      _collectDragRects();
    }

    _scheduleBandUpdate();
  }

  void _scheduleBandUpdate() {
    if (_bandUpdateScheduled) return;

    _bandUpdateScheduled = true;
    SchedulerBinding.instance.scheduleFrameCallback((_) {
      _bandUpdateScheduled = false;
      if (!mounted || !_bandActive) return;
      _applyBandSelection();
    });
    SchedulerBinding.instance.scheduleFrame();
  }

  void _handleBandUp(PointerEvent event) {
    _bandCandidate = false;
    _entryPressActive = false;

    if (!_bandActive) return;

    _applyBandSelection();
    _bandActive = false;
    _bandUpdateScheduled = false;
    _dragRects.clear();

    _bandRect.value = null;
  }

  void _collectDragRects() {
    final RenderBox? layer =
        _selectionLayerKey.currentContext?.findRenderObject() as RenderBox?;
    if (layer == null) return;

    for (final entry in controller.visibleEntries) {
      final RenderObject? object = entryTileKey(
        entry.path,
        owner: controller,
      ).currentContext?.findRenderObject();

      if (object is! RenderBox || !object.attached) continue;

      _dragRects[entry.path] =
          object.localToGlobal(Offset.zero, ancestor: layer) & object.size;
    }
  }

  void _applyBandSelection() {
    final Rect band = Rect.fromPoints(_bandStart!, _bandCurrent!);
    final Set<String> paths = <String>{..._bandBase};

    for (final tile in _dragRects.entries) {
      if (tile.value.overlaps(band)) paths.add(tile.key);
    }

    _bandRect.value = band;

    final List<rust.FileEntry> next = controller.visibleEntries
        .where((entry) => paths.contains(entry.path))
        .toList();

    if (_matchesSelection(next)) return;
    controller.selection.assignAll(next);
  }

  bool _matchesSelection(List<rust.FileEntry> next) {
    final List<rust.FileEntry> current = controller.selection;
    if (current.length != next.length) return false;
    for (int i = 0; i < next.length; i++) {
      if (current[i].path != next[i].path) return false;
    }
    return true;
  }

  /// Number of tiles per row in grid view (used by Up/Down to move a row).
  int get _gridColumns {
    final double usable = _viewportWidth - 36; // 18px padding on each side
    if (usable <= 0) return 1;
    // Mirrors SliverGridDelegateWithMaxCrossAxisExtent: ceil(width / (extent
    // + spacing)), with 132 extent and 6 spacing.
    final int columns = (usable / 138).ceil();
    return columns < 1 ? 1 : columns;
  }

  /// Roughly one screenful of entries, so PageUp/PageDown land where the eye
  /// expects regardless of the active view mode.
  int get _pageStep {
    switch (controller.viewMode.value) {
      case ExplorerViewMode.grid:
        final int rows = ((_viewportHeight - 40) / 114).floor();
        return (_gridColumns * (rows < 1 ? 1 : rows)).clamp(1, 500);
      case ExplorerViewMode.list:
        return (_viewportHeight / 29).floor().clamp(1, 200);
      case ExplorerViewMode.compact:
        return (_viewportHeight / 22).floor().clamp(1, 200);
      case ExplorerViewMode.columns:
        return (_viewportHeight / 27).floor().clamp(1, 200);
    }
  }

  /// Keyboard handler for the file list: arrows, Home/End, PageUp/PageDown,
  /// `Shift` selection and type-ahead. Combo shortcuts (Ctrl+C, Enter, ...)
  /// fall through to the surrounding [CallbackShortcuts].
  KeyEventResult _handleListKey(FocusNode node, KeyEvent event) {
    if (_keyboardBlocked) return KeyEventResult.ignored;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }

    final HardwareKeyboard keyboard = HardwareKeyboard.instance;
    final bool shift = keyboard.isShiftPressed;
    final bool control = keyboard.isControlPressed || keyboard.isMetaPressed;

    // Alt+ArrowUp (go to parent) and friends belong to shorter layers.
    if (keyboard.isAltPressed) return KeyEventResult.ignored;

    final LogicalKeyboardKey key = event.logicalKey;

    if (control) {
      if (key == LogicalKeyboardKey.space) {
        final List<rust.FileEntry> selection = controller.selection;
        if (selection.isNotEmpty) controller.toggleSelection(selection.last);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    // Plain Space toggles the preview pane, matching the toolbar button. When
    // split, only the focused pane's preview flips.
    if (key == LogicalKeyboardKey.space) {
      _togglePreviewPanel();
      return KeyEventResult.handled;
    }

    // Miller columns behave like yazi: Left/Right walk the folder tree while
    // Up/Down move the cursor inside the active column.
    if (controller.isColumnsLayout) {
      if (key == LogicalKeyboardKey.arrowLeft) {
        controller.goToParent();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowRight) {
        final List<rust.FileEntry> selection = controller.selection;
        if (selection.length == 1) {
          final rust.FileEntry entry = selection.single;
          if (entry.isDirectory) {
            controller.navigateTo(entry.path);
          } else {
            controller.openFile(entry);
          }
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp) {
        _moveSelection(-1, extend: shift);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowDown) {
        _moveSelection(1, extend: shift);
        return KeyEventResult.handled;
      }
    }

    final bool grid = controller.viewMode.value == ExplorerViewMode.grid;
    final int rowStep = grid ? _gridColumns : 1;

    if (key == LogicalKeyboardKey.arrowUp) {
      _moveSelection(-rowStep, extend: shift);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _moveSelection(rowStep, extend: shift);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      _moveSelection(-1, extend: shift);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _moveSelection(1, extend: shift);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.home) {
      _selectIndex(0, extend: shift);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.end) {
      _selectIndex(controller.visibleEntries.length - 1, extend: shift);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageUp) {
      _moveSelection(-_pageStep, extend: shift);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageDown) {
      _moveSelection(_pageStep, extend: shift);
      return KeyEventResult.handled;
    }

    // `/` toggles search; leave it to the outer shortcut map.
    if (key == LogicalKeyboardKey.slash) return KeyEventResult.ignored;

    final String? character = event.character;
    if (character != null && character.length == 1) {
      final int code = character.codeUnitAt(0);
      if (code >= 0x20 && code != 0x7f) {
        _typeAhead += character;
        _typeAheadTimer?.cancel();
        _typeAheadTimer = Timer(const Duration(milliseconds: 800), () {
          _typeAhead = '';
        });
        _jumpToTypeAhead();
        return KeyEventResult.handled;
      }
    }

    return KeyEventResult.ignored;
  }

  void _moveSelection(int delta, {required bool extend}) {
    final List<rust.FileEntry> list = controller.visibleEntries;
    if (list.isEmpty) return;

    final int current = _selectionIndex(list);
    final int next;
    if (current == -1) {
      next = delta >= 0 ? 0 : list.length - 1;
    } else {
      next = (current + delta).clamp(0, list.length - 1);
    }

    _applySelection(list[next], extend: extend);
  }

  void _selectIndex(int index, {required bool extend}) {
    final List<rust.FileEntry> list = controller.visibleEntries;
    if (list.isEmpty) return;

    _applySelection(list[index.clamp(0, list.length - 1)], extend: extend);
  }

  /// Index the keyboard cursor should move from. For a shift-range the anchor
  /// is fixed, so the moving end is whichever selection endpoint is farther
  /// from it (otherwise repeated `Shift+ArrowUp` would stay pinned to the
  /// anchor).
  int _selectionIndex(List<rust.FileEntry> list) {
    final List<rust.FileEntry> selection = controller.selection;
    if (selection.isEmpty) return -1;

    final int lastIndex = list.indexWhere(
      (entry) => entry.path == selection.last.path,
    );

    final String? anchor = controller.selectionAnchor.value;
    final int anchorIndex = anchor == null
        ? -1
        : list.indexWhere((entry) => entry.path == anchor);
    if (anchorIndex == -1) return lastIndex;

    final int firstIndex = list.indexWhere(
      (entry) => entry.path == selection.first.path,
    );
    if (firstIndex == -1) return lastIndex;

    return (firstIndex - anchorIndex).abs() >= (lastIndex - anchorIndex).abs()
        ? firstIndex
        : lastIndex;
  }

  void _applySelection(rust.FileEntry entry, {required bool extend}) {
    if (extend && controller.selection.isNotEmpty) {
      controller.selectRangeTo(entry);
    } else {
      controller.selectOnly(entry);
    }

    _revealEntry(entry);
  }

  void _jumpToTypeAhead() {
    final List<rust.FileEntry> list = controller.visibleEntries;
    if (list.isEmpty || _typeAhead.isEmpty) return;

    final String needle = _typeAhead.toLowerCase();
    final int index = list.indexWhere(
      (entry) => entry.name.toLowerCase().startsWith(needle),
    );
    if (index == -1) return;

    final rust.FileEntry entry = list[index];
    controller.selectOnly(entry);
    _revealEntry(entry);
  }

  void _revealEntry(rust.FileEntry entry) {
    final BuildContext? tile = entryTileKey(
      entry.path,
      owner: controller,
    ).currentContext;
    if (tile == null) return;

    Scrollable.ensureVisible(
      tile,
      duration: const Duration(milliseconds: 120),
      alignment: 0.5,
    );
  }

  Future<void> _openSelected() async {
    if (_keyboardBlocked) return;

    final List<rust.FileEntry> selected = controller.selection.toList();
    if (selected.isEmpty) return;

    if (widget.portalMode && Get.isRegistered<PortalPickController>()) {
      final PortalPickController picker = Get.find<PortalPickController>();
      if (selected.length == 1) {
        final rust.FileEntry entry = selected.first;
        if (entry.isDirectory) {
          await controller.openFile(entry);
        } else {
          await picker.tryConfirmWithEntry(entry);
        }
        return;
      }
      if (picker.visible?.isDirectoryMode != true &&
          picker.visible?.multiple == true) {
        await picker.confirm();
      }
      return;
    }

    for (final entry in selected) {
      await controller.openFile(entry);
    }
  }

  void _renameSelected(BuildContext context) {
    if (_keyboardBlocked) return;

    final List<rust.FileEntry> selected = controller.selection;
    if (selected.length != 1) return;

    _showRenameDialog(context, selected.first);
  }

  Future<void> _deleteSelected() async {
    if (_keyboardBlocked) return;

    await _removeSelection();
  }

  Future<void> _deleteSelectedPermanently() async {
    if (_keyboardBlocked) return;

    await _removeSelection(permanent: true);
  }

  Future<void> _removeSelection({bool permanent = false}) async {
    final List<rust.FileEntry> selected = controller.selection.toList();
    if (selected.isEmpty) return;

    if (permanent || controller.isCurrentInTrash) {
      final bool confirmed = await _confirm(
        title: 'Delete permanently?',
        message: selected.length == 1
            ? '"${selected.first.name}" will be permanently deleted. This action cannot be undone.'
            : '${selected.length} items will be permanently deleted. This action cannot be undone.',
        confirmLabel: 'Delete Permanently',
      );

      if (!confirmed) return;

      await controller.deletePermanently(selected);
      return;
    }

    final bool confirmTrash =
        Get.isRegistered<ThemeService>() &&
        Get.find<ThemeService>().confirmTrash.value;
    if (confirmTrash) {
      final bool confirmed = await _confirm(
        title: 'Move to Trash?',
        message: selected.length == 1
            ? '"${selected.first.name}" will be moved to Trash.'
            : '${selected.length} items will be moved to Trash.',
        confirmLabel: 'Move to Trash',
      );
      if (!confirmed) return;
    }

    await controller.trashEntries(selected);
  }

  void _copySelected() {
    if (_keyboardBlocked) return;

    final List<rust.FileEntry> selected = controller.selection;
    if (selected.isEmpty) return;

    controller.copyToClipboard(selected.toList());
  }

  void _cutSelected() {
    if (_keyboardBlocked) return;

    final List<rust.FileEntry> selected = controller.selection;
    if (selected.isEmpty) return;

    controller.cutToClipboard(selected.toList());
  }

  void _paste() {
    if (_keyboardBlocked) return;
    controller.pasteIntoCurrentDirectory();
  }

  void _selectAll() {
    if (_keyboardBlocked) return;
    controller.selectAll();
  }

  void _undo() {
    if (_keyboardBlocked) return;
    controller.undoLast();
  }

  void _clearSelection() {
    if (_keyboardBlocked) return;
    if (controller.selection.isNotEmpty) {
      controller.clearSelection();
      return;
    }
    if (Get.isRegistered<PortalPickController>()) {
      final PortalPickController picker = Get.find<PortalPickController>();
      if (picker.queue.isNotEmpty) {
        picker.cancelVisible();
      }
    }
  }

  void _refresh() {
    if (_keyboardBlocked) return;
    controller.refreshDirectory();
  }

  void _toggleSidebar() {
    if (_keyboardBlocked) return;
    controller.toggleSidebar();
  }

  void _togglePreviewPanel() {
    if (_keyboardBlocked || widget.portalMode) return;
    if (Get.isRegistered<ExplorerTabsController>() &&
        Get.find<ExplorerTabsController>().isSplit) {
      controller.panePreviewEnabled.value =
          !controller.panePreviewEnabled.value;
      return;
    }
    if (!Get.isRegistered<ThemeService>()) return;
    final ThemeService theme = Get.find<ThemeService>();
    theme.setPreviewEnabled(!theme.previewEnabled.value);
  }

  void _toggleHiddenFiles() {
    if (_keyboardBlocked) return;
    controller.toggleHiddenFiles();
  }

  void _startSearch() {
    controller.startSearch();
    controller.searchFocusNode.requestFocus();
  }

  void _editPath() {
    if (controller.isSearching.value) controller.stopSearch();
    controller.startPathEdit();
  }

  /// `/` toggles search: opens and focuses the field when search is off; if
  /// search is active but the list stole keyboard focus, `/` returns focus to
  /// the field. With the field focused, `/` is left to the text input so path
  /// queries (`.config/nvim`) can be typed; `Esc` ends the search.
  void _toggleSearch() {
    if (controller.isSearching.value) {
      if (controller.searchFocusNode.hasFocus) {
        controller.stopSearch();
      } else {
        controller.searchFocusNode.requestFocus();
      }
      return;
    }
    _startSearch();
  }

  void _openTerminal() {
    if (_keyboardBlocked) return;
    controller.openTerminal();
  }

  void _goToParent() {
    if (_keyboardBlocked) return;
    controller.goToParent();
  }

  void _newFolder(BuildContext context) {
    if (_keyboardBlocked) return;
    _showCreateEntryDialog(context, directory: true);
  }

  void _newFile(BuildContext context) {
    if (_keyboardBlocked) return;
    _showCreateEntryDialog(context, directory: false);
  }

  Widget _buildContent(BuildContext context) {
    return EntryTransitionScope(
      // Only a different folder restarts the reveal; refreshing, filtering or
      // selecting inside the same listing must not replay it.
      transitionKey: controller.currentPath.value,
      child: _buildContentBody(context),
    );
  }

  Widget _buildContentBody(BuildContext context) {
    final String? error = controller.errorMessage.value;
    if (error != null) {
      return _buildError(error);
    }

    final bool columns = controller.isColumnsLayout;
    final List<rust.FileEntry> entries = controller.visibleEntries;
    if (entries.isEmpty && !columns) {
      // Keep the loading read out of the surrounding content Obx: toggling it
      // must not rebuild the whole listing (or the Miller columns).
      final Widget empty = _buildEmpty();
      return Obx(
        () => controller.isLoading.value
            ? const Center(
                child: SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            : empty,
      );
    }

    void openMenu(rust.FileEntry entry, Offset position) {
      // Right-click is disabled in the portal chooser.
      if (widget.portalMode) return;

      if (!controller.isSelected(entry)) {
        controller.selectOnly(entry);
      }

      _showEntryMenu(context, entry, position);
    }

    // Miller columns always render all three panes, even while the active
    // folder is empty, so the parent and preview stay visible.
    final Widget view = switch (controller.viewMode.value) {
      ExplorerViewMode.grid => EntryGridView(
        entries: entries,
        selectedPaths: controller.selectedPaths,
        onPress: _handleEntryPress,
        onTap: _handleEntryTap,
        onOpen: _handleEntryOpen,
        onMenu: openMenu,
        onMiddleClick: _handleEntryMiddleClick,
        dragEntries: _dragEntriesFor,
        canDrop: controller.canDropEntries,
        onDrop: _moveEntriesTo,
        paneOwner: controller,
      ),
      ExplorerViewMode.list => EntryListView(
        entries: entries,
        selectedPaths: controller.selectedPaths,
        onPress: _handleEntryPress,
        onTap: _handleEntryTap,
        onOpen: _handleEntryOpen,
        onMenu: openMenu,
        onMiddleClick: _handleEntryMiddleClick,
        dragEntries: _dragEntriesFor,
        canDrop: controller.canDropEntries,
        onDrop: _moveEntriesTo,
        paneOwner: controller,
      ),
      ExplorerViewMode.compact => EntryCompactView(
        entries: entries,
        selectedPaths: controller.selectedPaths,
        onPress: _handleEntryPress,
        onTap: _handleEntryTap,
        onOpen: _handleEntryOpen,
        onMenu: openMenu,
        onMiddleClick: _handleEntryMiddleClick,
        dragEntries: _dragEntriesFor,
        canDrop: controller.canDropEntries,
        onDrop: _moveEntriesTo,
        paneOwner: controller,
      ),
      ExplorerViewMode.columns =>
        columns
            ? EntryColumnsView(
                entries: entries,
                // Pass the observables themselves; the side columns subscribe
                // internally so cursor moves never rebuild this whole body.
                parentEntries: controller.columnParentEntries,
                previewEntries: controller.columnPreviewEntries,
                previewFile: controller.columnPreviewFile,
                selectedPaths: controller.selectedPaths,
                currentPath: controller.currentPath.value,
                previewPath: controller.columnPreviewPath,
                onPress: _handleEntryPress,
                onTap: _handleEntryTap,
                onOpen: _handleEntryOpen,
                onMenu: openMenu,
                onNavigate: _navigateColumnEntry,
                onPreview: _previewColumnEntry,
                onMiddleClick: _handleEntryMiddleClick,
                dragEntries: _dragEntriesFor,
                canDrop: controller.canDropEntries,
                onDrop: _moveEntriesTo,
                paneOwner: controller,
              )
            : EntryListView(
                // Recents and other virtual locations have no parent folder;
                // they fall back to the regular list.
                entries: entries,
                selectedPaths: controller.selectedPaths,
                onPress: _handleEntryPress,
                onTap: _handleEntryTap,
                onOpen: _handleEntryOpen,
                onMenu: openMenu,
                onMiddleClick: _handleEntryMiddleClick,
                dragEntries: _dragEntriesFor,
                canDrop: controller.canDropEntries,
                onDrop: _moveEntriesTo,
                paneOwner: controller,
              ),
    };

    return Obx(
      () => _LoadingShroud(loading: controller.isLoading.value, child: view),
    );
  }

  void _handleEntryMiddleClick(rust.FileEntry entry) {
    if (widget.portalMode) return;
    if (entry.isDirectory && Get.isRegistered<ExplorerTabsController>()) {
      Get.find<ExplorerTabsController>().addTab(path: entry.path);
    }
  }

  /// Activates an entry clicked in a Miller-columns side pane: folders are
  /// entered, files open. The side panes never change the selection, so the
  /// main column's selection stays intact.
  void _navigateColumnEntry(rust.FileEntry entry) {
    _notifyPaneFocus();
    if (entry.isDirectory) {
      controller.navigateTo(entry.path);
    } else {
      controller.openFile(entry);
    }
    _restoreSearchFocus();
  }

  /// Previews a file clicked in a Miller-columns side pane. Selecting it fills
  /// the preview pane (and the docked preview panel) with the file's content,
  /// so the first click shows a preview; a double-click opens the file.
  void _previewColumnEntry(rust.FileEntry entry) {
    _notifyPaneFocus();
    controller.selectOnly(entry);
  }

  /// True while a portal Save-As request drives this pane: the list exists to
  /// choose a destination folder, so files must not be selectable there.
  bool get _portalSaveMode =>
      widget.portalMode &&
      Get.isRegistered<PortalPickController>() &&
      Get.find<PortalPickController>().visible?.saveMode == true;

  void _handleEntryPress(rust.FileEntry entry) {
    _notifyPaneFocus();
    _restoreSearchFocus();
    _entryPressActive = true;

    // Save-As never picks a file: only folders are navigation targets.
    if (_portalSaveMode && entry.isFile) return;

    final HardwareKeyboard keyboard = HardwareKeyboard.instance;
    _pressWasModifier =
        keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isShiftPressed;

    if (keyboard.isControlPressed || keyboard.isMetaPressed) {
      controller.toggleSelection(entry);
      return;
    }

    if (keyboard.isShiftPressed) {
      controller.selectRangeTo(entry);
      return;
    }

    if (!controller.isSelected(entry)) {
      controller.selectOnly(entry);
      return;
    }
  }

  void _handleEntryTap(rust.FileEntry entry) {
    // Modifier handling already happened at press time (see
    // [_handleEntryPress]); re-reading the keyboard here races the user
    // releasing Ctrl mid-click and would collapse the selection.
    if (_pressWasModifier) return;

    // Keep Save-As from selecting a file on click-release either.
    if (_portalSaveMode && entry.isFile) return;

    if (controller.selection.length > 1) {
      controller.selectOnly(entry);
    }
  }

  List<rust.FileEntry> _dragEntriesFor(rust.FileEntry entry) {
    if (controller.isSelected(entry) && controller.selection.length > 1) {
      return controller.selectionSnapshot;
    }

    return <rust.FileEntry>[entry];
  }

  void _moveEntriesTo(
    List<rust.FileEntry> entries,
    String destinationDirectory,
  ) {
    if (!controller.canDropEntries(entries, destinationDirectory)) return;

    controller.moveEntries(
      entries: entries,
      destinationDirectory: destinationDirectory,
    );
  }

  void _handleEntryOpen(rust.FileEntry entry) {
    // Save-As only navigates folders; a file is never a pick target there.
    if (_portalSaveMode && entry.isFile) return;

    _notifyPaneFocus();
    controller.selectOnly(entry);
    // In portal-picker mode a double-click acts as the dialog's confirm.
    if (Get.isRegistered<PortalPickController>()) {
      final PortalPickController picker = Get.find<PortalPickController>();
      unawaited(
        picker.tryConfirmWithEntry(entry).then((bool confirmed) {
          if (confirmed) return;
          controller.openFile(entry);
          _restoreSearchFocus();
        }),
      );
      return;
    }
    controller.openFile(entry);
    _restoreSearchFocus();
  }
}
