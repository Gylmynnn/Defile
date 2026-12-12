import 'dart:io';

import 'package:defile/src/rust/api/file_entry.dart' as rust;
import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart' show RenderAbstractViewport;
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;
import 'package:super_clipboard/super_clipboard.dart'
    show SimplePlatformCodec, SimpleValueFormat;
import 'package:super_drag_and_drop/super_drag_and_drop.dart';

import '../../../../theme/app_theme.dart';
import '../../services/theme_service.dart';
import '../../utils/album_art.dart';
import '../../utils/file_types.dart';
import '../../utils/formatters.dart';
import '../../utils/video_thumbnail.dart';
import 'entry_glyphs.dart';
import 'entry_transition.dart';
import 'hover_region.dart';
import 'image_thumbnail.dart';
import 'memory_thumbnail.dart';
import 'preview_panel.dart';
import 'themed_icon.dart';

typedef EntryOpenCallback = void Function(rust.FileEntry entry);
typedef EntryMenuCallback = void Function(
  rust.FileEntry entry,
  Offset position,
);
typedef EntryDragEntriesCallback = List<rust.FileEntry> Function(
  rust.FileEntry entry,
);
typedef EntryCanDropCallback = bool Function(
  List<rust.FileEntry> entries,
  String destinationDirectory,
);
typedef EntryDropCallback = void Function(
  List<rust.FileEntry> entries,
  String destinationDirectory,
);

final Map<String, GlobalKey> _entryKeys = <String, GlobalKey>{};

// Keys cached per path to avoid re-allocating a GlobalKey on every tile build.
// When the registry grows large, keys with unmounted contexts are pruned to
// prevent memory leaks as different directories are browsed.
//
// The optional [owner] (the pane's controller) namespaces the keys because
// split view can show the very same file in two panes at once, and a GlobalKey
// must never appear on two widgets simultaneously.
GlobalKey entryTileKey(String path, {Object? owner}) {
  final String key = '${identityHashCode(owner)}\u001f$path';
  final GlobalKey? existing = _entryKeys[key];
  if (existing != null) return existing;

  if (_entryKeys.length > 128) {
    _entryKeys.removeWhere((_, k) => k.currentContext == null);
  }

  final GlobalKey created = GlobalKey();
  _entryKeys[key] = created;
  return created;
}

Duration get _selectionAnimationDuration {
  if (!Get.isRegistered<ThemeService>()) {
    return const Duration(milliseconds: 120);
  }
  return Get.find<ThemeService>().animationsEnabled.value
      ? const Duration(milliseconds: 120)
      : Duration.zero;
}

/// Reveal duration for a Miller column when its contents change. Zero when
/// animations are turned off in Settings, which also short-circuits the
/// controller in [_ColumnReveal].
Duration get _columnsAnimationDuration {
  if (!Get.isRegistered<ThemeService>()) {
    return const Duration(milliseconds: 160);
  }
  return Get.find<ThemeService>().animationsEnabled.value
      ? const Duration(milliseconds: 160)
      : Duration.zero;
}

class EntryGridView extends StatelessWidget {
  const EntryGridView({
    super.key,
    required this.entries,
    required this.selectedPaths,
    required this.onPress,
    required this.onTap,
    required this.onOpen,
    required this.onMenu,
    this.onMiddleClick,
    this.dragEntries,
    this.canDrop,
    this.onDrop,
    this.paneOwner,
  });

  final List<rust.FileEntry> entries;
  final RxSet<String> selectedPaths;
  final EntryOpenCallback onPress;
  final EntryOpenCallback onTap;
  final EntryOpenCallback onOpen;
  final EntryMenuCallback onMenu;
  final EntryOpenCallback? onMiddleClick;
  final EntryDragEntriesCallback? dragEntries;
  final EntryCanDropCallback? canDrop;
  final EntryDropCallback? onDrop;
  final Object? paneOwner;

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 24),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 132,
        mainAxisExtent: 104,
        crossAxisSpacing: 6,
        mainAxisSpacing: 10,
      ),
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final entry = entries[index];

        return EntryReveal(
          index: index,
          child: _EntryDragWrapper(
            entry: entry,
            dragEntries: dragEntries,
            canDrop: canDrop,
            onDrop: onDrop,
            child: _GridTile(
              entry: entry,
              selectedPaths: selectedPaths,
              onPress: () => onPress(entry),
              onTap: () => onTap(entry),
              onOpen: () => onOpen(entry),
              onMenu: (position) => onMenu(entry, position),
              onMiddleClick: onMiddleClick == null
                  ? null
                  : () => onMiddleClick!(entry),
              paneOwner: paneOwner,
            ),
          ),
        );
      },
    );
  }
}

class _GridTile extends StatelessWidget {
  const _GridTile({
    required this.entry,
    required this.selectedPaths,
    required this.onPress,
    required this.onTap,
    required this.onOpen,
    required this.onMenu,
    this.onMiddleClick,
    this.paneOwner,
  });

  final rust.FileEntry entry;
  final RxSet<String> selectedPaths;
  final VoidCallback onPress;
  final VoidCallback onTap;
  final VoidCallback onOpen;
  final ValueChanged<Offset> onMenu;
  final VoidCallback? onMiddleClick;
  final Object? paneOwner;

  @override
  Widget build(BuildContext context) {
    final Widget content = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox(
          height: 62,
          child: Center(child: _EntryGlyph(entry: entry)),
        ),
        const SizedBox(height: 6),
        Text(
          entry.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 11.5,
            color: context.colors.textPrimary,
            height: 1.2,
          ),
        ),
      ],
    );

    return HoverRegion(
      key: entryTileKey(entry.path, owner: paneOwner),
      builder: (context, hovered) {
        // A slow frame can stretch a plain left-click past the long-press
        // deadline; hold-to-menu is meant for touch/stylus only, so remember
        // which kind of pointer went down and ignore mouse long-presses.
        PointerDeviceKind? pressKind;
        return Listener(
          onPointerDown: (event) {
            pressKind = event.kind;
            if (event.buttons == kPrimaryButton) onPress();
          },
          child: GestureDetector(
            onTap: onTap,
            onDoubleTap: onOpen,
            onTertiaryTapUp: (_) => onMiddleClick?.call(),
            onSecondaryTapDown: (details) => onMenu(details.globalPosition),
            onLongPressStart: (details) {
              if (pressKind == PointerDeviceKind.mouse) return;
              onMenu(details.globalPosition);
            },
            child: Obx(() {
              final bool selected = selectedPaths.contains(entry.path);

              return AnimatedContainer(
                duration: _selectionAnimationDuration,
                curve: Curves.easeOut,
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                decoration: BoxDecoration(
                  color: selected
                      ? context.colors.selection
                      : hovered
                      ? context.colors.hover
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(
                    color: selected
                        ? context.colors.selectionBorder
                        : hovered
                        ? context.colors.border
                        : Colors.transparent,
                  ),
                ),
                child: content,
              );
            }),
          ),
        );
      },
    );
  }
}

class EntryListView extends StatelessWidget {
  const EntryListView({
    super.key,
    required this.entries,
    required this.selectedPaths,
    required this.onPress,
    required this.onTap,
    required this.onOpen,
    required this.onMenu,
    this.onMiddleClick,
    this.dragEntries,
    this.canDrop,
    this.onDrop,
    this.paneOwner,
  });

  final List<rust.FileEntry> entries;
  final RxSet<String> selectedPaths;
  final EntryOpenCallback onPress;
  final EntryOpenCallback onTap;
  final EntryOpenCallback onOpen;
  final EntryMenuCallback onMenu;
  final EntryOpenCallback? onMiddleClick;
  final EntryDragEntriesCallback? dragEntries;
  final EntryCanDropCallback? canDrop;
  final EntryDropCallback? onDrop;
  final Object? paneOwner;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 18),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: context.colors.divider)),
          ),
          child: Row(
            children: [
              SizedBox(width: 24),
              Expanded(child: Text('Name', style: _headerStyle(context))),
              SizedBox(
                width: 92,
                child: Text('Size', style: _headerStyle(context)),
              ),
              SizedBox(
                width: 158,
                child: Text('Modified', style: _headerStyle(context)),
              ),
              SizedBox(
                width: 64,
                child: Text('Type', style: _headerStyle(context)),
              ),
              SizedBox(width: 30),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(vertical: 4),
            itemCount: entries.length,
            itemBuilder: (context, index) {
              final entry = entries[index];

              return EntryReveal(
                index: index,
                child: _EntryDragWrapper(
                  entry: entry,
                  dragEntries: dragEntries,
                  canDrop: canDrop,
                  onDrop: onDrop,
                  child: _ListRow(
                    entry: entry,
                    selectedPaths: selectedPaths,
                    onPress: () => onPress(entry),
                    onTap: () => onTap(entry),
                    onOpen: () => onOpen(entry),
                    onMenu: (position) => onMenu(entry, position),
                    onMiddleClick: onMiddleClick == null
                        ? null
                        : () => onMiddleClick!(entry),
                    paneOwner: paneOwner,
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

TextStyle _headerStyle(BuildContext context) => TextStyle(
  fontSize: 11.5,
  fontWeight: FontWeight.w600,
  color: context.colors.textFaint,
);

class _ListRow extends StatelessWidget {
  const _ListRow({
    required this.entry,
    required this.selectedPaths,
    required this.onPress,
    required this.onTap,
    required this.onOpen,
    required this.onMenu,
    this.onMiddleClick,
    this.paneOwner,
  });

  final rust.FileEntry entry;
  final RxSet<String> selectedPaths;
  final VoidCallback onPress;
  final VoidCallback onTap;
  final VoidCallback onOpen;
  final ValueChanged<Offset> onMenu;
  final VoidCallback? onMiddleClick;
  final Object? paneOwner;

  @override
  Widget build(BuildContext context) {
    return HoverRegion(
      key: entryTileKey(entry.path, owner: paneOwner),
      builder: (context, hovered) {
        final Widget content = Row(
          children: [
            SizedBox(width: 24, child: _EntryMiniIcon(entry: entry)),
            Expanded(
              child: Text(
                entry.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  color: context.colors.textPrimary,
                ),
              ),
            ),
            SizedBox(
              width: 92,
              child: Text(
                entry.isFile ? formatBytes(entry.sizeBytes) : '—',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  color: context.colors.textSecondary,
                ),
              ),
            ),
            SizedBox(
              width: 158,
              child: Text(
                formatDate(entry.modifiedSeconds.toInt()),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  color: context.colors.textSecondary,
                ),
              ),
            ),
            SizedBox(
              width: 64,
              child: Text(
                entry.isDirectory ? 'Folder' : fileTypeShortLabel(entry.name),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11.5,
                  color: context.colors.textSecondary,
                ),
              ),
            ),
            SizedBox(
              width: 26,
              child: hovered
                  ? InkWell(
                      onTap: () {
                        final RenderBox box =
                            context.findRenderObject()! as RenderBox;
                        onMenu(box.localToGlobal(box.size.center(Offset.zero)));
                      },
                      borderRadius: BorderRadius.circular(4),
                      child: Icon(
                        Icons.more_horiz,
                        size: 16,
                        color: context.colors.textSecondary,
                      ),
                    )
                  : null,
            ),
          ],
        );

        return Listener(
          onPointerDown: (event) {
            if (event.buttons == kPrimaryButton) onPress();
          },
          child: GestureDetector(
            onTap: onTap,
            onDoubleTap: onOpen,
            onTertiaryTapUp: (_) => onMiddleClick?.call(),
            onSecondaryTapDown: (details) => onMenu(details.globalPosition),
            child: Obx(() {
              final bool selected = selectedPaths.contains(entry.path);

              return AnimatedContainer(
                duration: _selectionAnimationDuration,
                curve: Curves.easeOut,
                height: 29,
                margin: const EdgeInsets.symmetric(horizontal: 8),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: selected
                      ? context.colors.selection
                      : hovered
                      ? context.colors.hover
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(
                    color: selected
                        ? context.colors.selectionBorder
                        : Colors.transparent,
                  ),
                ),
                child: content,
              );
            }),
          ),
        );
      },
    );
  }
}

/// Miller-columns ("nested list" / yazi) layout: parent folder, active folder
/// and a preview of the focused entry, side by side.
///
/// The side columns observe their [RxList]s directly, so cursor moves only
/// rebuild the column that changed (plus the per-row selection highlights) —
/// never the whole three-pane view. The parent column receives the plain
/// [currentPath] and auto-scrolls the active folder into view.
///
/// The right column is a true preview: a selected folder lists its contents,
/// a selected file renders its content (image/text/PDF/...). That is why a
/// click on a file in a side column previews it ([onPreview]) instead of
/// opening it straight away — opening is reserved for a double-click.
class EntryColumnsView extends StatelessWidget {
  const EntryColumnsView({
    super.key,
    required this.entries,
    required this.parentEntries,
    required this.previewEntries,
    required this.selectedPaths,
    required this.currentPath,
    required this.previewPath,
    required this.previewFile,
    required this.onPress,
    required this.onTap,
    required this.onOpen,
    required this.onMenu,
    required this.onNavigate,
    required this.onPreview,
    this.onMiddleClick,
    this.dragEntries,
    this.canDrop,
    this.onDrop,
    this.paneOwner,
  });

  final List<rust.FileEntry> entries;
  final RxList<rust.FileEntry> parentEntries;
  final RxList<rust.FileEntry> previewEntries;
  final RxSet<String> selectedPaths;
  final String currentPath;

  /// Folder shown in the preview column; empty when nothing (or a file) is
  /// selected. A file is rendered through [previewFile] instead.
  final RxString previewPath;

  /// File shown in the preview column, or null when the column lists a folder.
  final Rxn<rust.FileEntry> previewFile;

  final EntryOpenCallback onPress;
  final EntryOpenCallback onTap;
  final EntryOpenCallback onOpen;
  final EntryMenuCallback onMenu;

  /// Jumps into a folder clicked in one of the side columns.
  final EntryOpenCallback onNavigate;

  /// Previews a file clicked in a side column instead of opening it.
  final EntryOpenCallback onPreview;

  final EntryOpenCallback? onMiddleClick;
  final EntryDragEntriesCallback? dragEntries;
  final EntryCanDropCallback? canDrop;
  final EntryDropCallback? onDrop;
  final Object? paneOwner;

  /// One pending auto-reveal at a time: rebuilding the active parent row
  /// several times while a listing settles must not queue duplicate scrolls.
  static String? _scheduledReveal;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: RepaintBoundary(child: _buildParentColumn(context))),
        _divider(context),
        Expanded(child: RepaintBoundary(child: _buildCurrentColumn(context))),
        _divider(context),
        Expanded(child: RepaintBoundary(child: _buildPreviewColumn(context))),
      ],
    );
  }

  /// Previewing a file starts on press so it feels immediate; folders wait for
  /// the tap, otherwise a drag starting on a folder would navigate away mid
  /// drag.
  void _sidePress(rust.FileEntry entry) {
    if (!entry.isDirectory) onPreview(entry);
  }

  /// Folder rows drill down on tap; file rows already previewed on press.
  void _sideTap(rust.FileEntry entry) {
    if (entry.isDirectory) onNavigate(entry);
  }

  Widget _divider(BuildContext context) =>
      Container(width: 1, color: context.colors.divider);

  Widget _buildParentColumn(BuildContext context) {
    return Obx(() {
      final List<rust.FileEntry> items = parentEntries.toList();
      final String shownPath = currentPath.isEmpty
          ? ''
          : p.dirname(currentPath);

      if (items.isEmpty) return const SizedBox.shrink();

      return ListView.builder(
        // The parent pane is context, not focus: it deliberately skips the
        // full-column fade (an opacity layer over a long listing repaints the
        // whole pane every frame) and the selection subscription. Switching
        // folders then stays cheap even in huge directories.
        padding: const EdgeInsets.symmetric(vertical: 4),
        itemCount: items.length,
        itemBuilder: (context, index) {
          final entry = items[index];
          final bool isCurrent = entry.path == currentPath;

          final Widget row = _ColumnRow(
            entry: entry,
            selectedPaths: selectedPaths,
            selected: isCurrent,
            watchSelection: false,
            tileKey: isCurrent
                ? entryTileKey('@parent:$shownPath', owner: paneOwner)
                : null,
            onPress: () => _sidePress(entry),
            onTap: () => _sideTap(entry),
            onOpen: () => onNavigate(entry),
            paneOwner: paneOwner,
          );

          // The active folder's row carries its tile key; once it mounts,
          // bring it into view so keyboard navigation stays visible.
          if (isCurrent) _scheduleReveal();

          return row;
        },
      );
    });
  }

  void _scheduleReveal() {
    final String signature = '${identityHashCode(paneOwner)}|$currentPath';
    if (_scheduledReveal == signature) return;
    _scheduledReveal = signature;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scheduledReveal == signature) _scheduledReveal = null;

      final BuildContext? tile = entryTileKey(
        '@parent:${currentPath.isEmpty ? '' : p.dirname(currentPath)}',
        owner: paneOwner,
      ).currentContext;
      if (tile == null) return;

      final RenderObject? object = tile.findRenderObject();
      if (object is! RenderBox || !object.attached || !object.hasSize) return;

      // Only scroll when the active row is actually off-screen. Re-centring on
      // every rebuild would fight a manual scroll of the parent column — and
      // the row is rebuilt a lot while walking a deep tree.
      Duration duration = _columnsAnimationDuration;
      final RenderObject? viewportObject = RenderAbstractViewport.maybeOf(
        object,
      );
      if (viewportObject is RenderBox &&
          viewportObject.attached &&
          viewportObject.hasSize) {
        final Rect tileRect = MatrixUtils.transformRect(
          object.getTransformTo(viewportObject),
          Offset.zero & object.size,
        );
        final Rect visible = Offset.zero & viewportObject.size;
        if (visible.contains(tileRect.topLeft) &&
            visible.contains(tileRect.bottomRight)) {
          return;
        }

        // Jump when the row is more than a screenful away. Animating across a
        // long listing builds every row on the way, which is exactly the
        // stall that made the parent column feel heavy in huge folders.
        final double gap = tileRect.top > visible.bottom
            ? tileRect.top - visible.bottom
            : visible.top - tileRect.bottom;
        if (gap > visible.height) duration = Duration.zero;
      }

      Scrollable.ensureVisible(tile, alignment: 0.5, duration: duration);
    });
  }

  Widget _buildCurrentColumn(BuildContext context) {
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 4),
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final entry = entries[index];

        return EntryReveal(
          index: index,
          child: _EntryDragWrapper(
            entry: entry,
            dragEntries: dragEntries,
            canDrop: canDrop,
            onDrop: onDrop,
            child: _ColumnRow(
              entry: entry,
              selectedPaths: selectedPaths,
              tileKey: entryTileKey(entry.path, owner: paneOwner),
              onPress: () => onPress(entry),
              onTap: () => onTap(entry),
              onOpen: () => onOpen(entry),
              onMenu: (position) => onMenu(entry, position),
              onMiddleClick: onMiddleClick == null
                  ? null
                  : () => onMiddleClick!(entry),
              paneOwner: paneOwner,
            ),
          ),
        );
      },
    );
  }

  Widget _buildPreviewColumn(BuildContext context) {
    return Obx(() {
      final rust.FileEntry? file = previewFile.value;
      final String target = previewPath.value;

      final Widget child;
      final String revealKey;

      if (file != null) {
        // A selected file previews its content in place, so a click on an
        // image or document shows it before anything opens.
        revealKey = 'file:${file.path}';
        child = _ColumnFilePreview(file: file);
      } else if (target.isEmpty) {
        revealKey = 'empty';
        child = const _ColumnPlaceholder(
          icon: CupertinoIcons.sidebar_right,
          label: 'Select a folder',
        );
      } else {
        final List<rust.FileEntry> items = previewEntries.toList();
        revealKey = 'dir:$target';

        child = items.isEmpty
            ? const _ColumnPlaceholder(
                icon: CupertinoIcons.folder,
                label: 'Empty folder',
              )
            : ListView.builder(
                // A fresh folder starts at the top instead of inheriting the
                // previous preview's scroll offset.
                key: ValueKey<String>(target),
                padding: const EdgeInsets.symmetric(vertical: 4),
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final entry = items[index];

                  return _ColumnRow(
                    entry: entry,
                    selectedPaths: selectedPaths,
                    watchSelection: false,
                    onPress: () => _sidePress(entry),
                    onTap: () => _sideTap(entry),
                    onOpen: () => onNavigate(entry),
                    paneOwner: paneOwner,
                  );
                },
              );
      }

      return _ColumnReveal(revealKey: revealKey, child: child);
    });
  }
}

/// Fades a column's contents in whenever [revealKey] changes (another folder
/// opened, another file selected). A single child stays mounted at a time, so
/// the per-row [GlobalKey]s in the listings are never duplicated the way an
/// [AnimatedSwitcher] would.
class _ColumnReveal extends StatefulWidget {
  const _ColumnReveal({required this.revealKey, required this.child});

  final String revealKey;
  final Widget child;

  @override
  State<_ColumnReveal> createState() => _ColumnRevealState();
}

class _ColumnRevealState extends State<_ColumnReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _columnsAnimationDuration,
    value: 1,
  );
  late final CurvedAnimation _opacity = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );

  @override
  void didUpdateWidget(covariant _ColumnReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revealKey == widget.revealKey) return;

    if (_columnsAnimationDuration == Duration.zero) {
      _controller.value = 1;
    } else {
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _opacity.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FadeTransition(opacity: _opacity, child: widget.child);
  }
}

/// Compact file preview used by the Miller-columns preview pane: the shared
/// [PreviewPane] (content above, INFORMATION card below).
class _ColumnFilePreview extends StatelessWidget {
  const _ColumnFilePreview({required this.file});

  final rust.FileEntry file;

  @override
  Widget build(BuildContext context) {
    return PreviewPane(file: file);
  }
}

class _ColumnPlaceholder extends StatelessWidget {
  const _ColumnPlaceholder({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 22, color: context.colors.textFaint),
            const SizedBox(height: 8),
            Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11.5, color: context.colors.textFaint),
            ),
          ],
        ),
      ),
    );
  }
}

class _ColumnRow extends StatelessWidget {
  const _ColumnRow({
    required this.entry,
    required this.selectedPaths,
    required this.onPress,
    required this.onTap,
    required this.onOpen,
    this.selected = false,
    this.onMenu,
    this.onMiddleClick,
    this.paneOwner,
    this.watchSelection = true,
    this.tileKey,
  });

  final rust.FileEntry entry;
  final RxSet<String> selectedPaths;
  final bool selected;

  /// Whether this row follows the shared selection set. The side panes only
  /// need the fixed [selected] flag, so they opt out: a toggle in the active
  /// column then rebuilds no side-pane rows.
  final bool watchSelection;

  /// Tile key used to look the row up (parent-column auto reveal). The active
  /// column keys every row for the selection band; side rows leave this null.
  final Key? tileKey;

  final VoidCallback onPress;
  final VoidCallback onTap;
  final VoidCallback onOpen;
  final ValueChanged<Offset>? onMenu;
  final VoidCallback? onMiddleClick;
  final Object? paneOwner;

  @override
  Widget build(BuildContext context) {
    final Widget content = Row(
      children: [
        SizedBox(width: 20, child: _EntryMiniIcon(entry: entry)),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            entry.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: context.colors.textPrimary),
          ),
        ),
        if (entry.isDirectory)
          Icon(
            CupertinoIcons.chevron_right,
            size: 10,
            color: context.colors.textFaint,
          ),
      ],
    );

    return HoverRegion(
      key: tileKey,
      builder: (context, hovered) {
        Widget buildRow(bool isSelected) {
          return AnimatedContainer(
            duration: _selectionAnimationDuration,
            curve: Curves.easeOut,
            height: 27,
            margin: const EdgeInsets.symmetric(horizontal: 6),
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: isSelected
                  ? context.colors.selection
                  : hovered
                  ? context.colors.hover
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(4),
              border: Border.all(
                color: isSelected
                    ? context.colors.selectionBorder
                    : Colors.transparent,
              ),
            ),
            child: content,
          );
        }

        return Listener(
          onPointerDown: (event) {
            if (event.buttons == kPrimaryButton) onPress();
          },
          child: GestureDetector(
            onTap: onTap,
            onDoubleTap: onOpen,
            onTertiaryTapUp: (_) => onMiddleClick?.call(),
            onSecondaryTapDown: onMenu == null
                ? null
                : (details) => onMenu!(details.globalPosition),
            child: watchSelection
                ? Obx(() {
                    // The observable is read first so GetX always registers
                    // this builder, even for rows selected by a fixed flag.
                    final bool isSelected =
                        selectedPaths.contains(entry.path) || selected;
                    return buildRow(isSelected);
                  })
                : buildRow(selected),
          ),
        );
      },
    );
  }
}

class EntryCompactView extends StatelessWidget {
  const EntryCompactView({
    super.key,
    required this.entries,
    required this.selectedPaths,
    required this.onPress,
    required this.onTap,
    required this.onOpen,
    required this.onMenu,
    this.onMiddleClick,
    this.dragEntries,
    this.canDrop,
    this.onDrop,
    this.paneOwner,
  });

  final List<rust.FileEntry> entries;
  final RxSet<String> selectedPaths;
  final EntryOpenCallback onPress;
  final EntryOpenCallback onTap;
  final EntryOpenCallback onOpen;
  final EntryMenuCallback onMenu;
  final EntryOpenCallback? onMiddleClick;
  final EntryDragEntriesCallback? dragEntries;
  final EntryCanDropCallback? canDrop;
  final EntryDropCallback? onDrop;
  final Object? paneOwner;

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 3),
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final entry = entries[index];

        return EntryReveal(
          index: index,
          child: _EntryDragWrapper(
            entry: entry,
            dragEntries: dragEntries,
            canDrop: canDrop,
            onDrop: onDrop,
            child: _CompactRow(
              entry: entry,
              selectedPaths: selectedPaths,
              onPress: () => onPress(entry),
              onTap: () => onTap(entry),
              onOpen: () => onOpen(entry),
              onMenu: (position) => onMenu(entry, position),
              onMiddleClick: onMiddleClick == null
                  ? null
                  : () => onMiddleClick!(entry),
              paneOwner: paneOwner,
            ),
          ),
        );
      },
    );
  }
}

class _CompactRow extends StatelessWidget {
  const _CompactRow({
    required this.entry,
    required this.selectedPaths,
    required this.onPress,
    required this.onTap,
    required this.onOpen,
    required this.onMenu,
    this.onMiddleClick,
    this.paneOwner,
  });

  final rust.FileEntry entry;
  final RxSet<String> selectedPaths;
  final VoidCallback onPress;
  final VoidCallback onTap;
  final VoidCallback onOpen;
  final ValueChanged<Offset> onMenu;
  final VoidCallback? onMiddleClick;
  final Object? paneOwner;

  @override
  Widget build(BuildContext context) {
    final Widget content = Row(
      children: [
        SizedBox(width: 20, child: _EntryMiniIcon(entry: entry)),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            entry.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: context.colors.textPrimary),
          ),
        ),
      ],
    );

    return HoverRegion(
      key: entryTileKey(entry.path, owner: paneOwner),
      builder: (context, hovered) {
        return Listener(
          onPointerDown: (event) {
            if (event.buttons == kPrimaryButton) onPress();
          },
          child: GestureDetector(
            onTap: onTap,
            onDoubleTap: onOpen,
            onTertiaryTapUp: (_) => onMiddleClick?.call(),
            onSecondaryTapDown: (details) => onMenu(details.globalPosition),
            child: Obx(() {
              final bool selected = selectedPaths.contains(entry.path);

              return AnimatedContainer(
                duration: _selectionAnimationDuration,
                curve: Curves.easeOut,
                height: 22,
                margin: const EdgeInsets.symmetric(horizontal: 8),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                decoration: BoxDecoration(
                  color: selected
                      ? context.colors.selection
                      : hovered
                      ? context.colors.hover
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(
                    color: selected
                        ? context.colors.selectionBorder
                        : Colors.transparent,
                  ),
                ),
                child: content,
              );
            }),
          ),
        );
      },
    );
  }
}

class _EntryDragWrapper extends StatefulWidget {
  const _EntryDragWrapper({
    required this.entry,
    required this.child,
    this.dragEntries,
    this.canDrop,
    this.onDrop,
  });

  final rust.FileEntry entry;
  final Widget child;
  final EntryDragEntriesCallback? dragEntries;
  final EntryCanDropCallback? canDrop;
  final EntryDropCallback? onDrop;

  @override
  State<_EntryDragWrapper> createState() => _EntryDragWrapperState();
}

/// text/uri-list carrying the whole selection in a single item so external
/// applications receive every dragged file in one drop.
const SimpleValueFormat<List<Uri>> _fileUriListFormat =
    SimpleValueFormat<List<Uri>>(
      linux: SimplePlatformCodec<List<Uri>>(
        formats: ['text/uri-list'],
        onEncode: _uriListToSystem,
      ),
      fallback: SimplePlatformCodec<List<Uri>>(
        formats: ['text/uri-list'],
        onEncode: _uriListToSystem,
      ),
    );

String _uriListToSystem(List<Uri> uris, PlatformFormat format) =>
    uris.map((Uri uri) => uri.toString()).join('\r\n');

/// Builds the native drag payload for a selection. The full path list rides
/// along as [DragItem.localData] so an in-app drop target can reconstruct the
/// entries without touching the filesystem. Returns null for an empty
/// selection, which cancels the drag before it starts.
Future<DragItem?> buildEntryDragItem(List<rust.FileEntry> entries) async {
  if (entries.isEmpty) return null;

  final List<String> paths = entries
      .map((rust.FileEntry entry) => entry.path)
      .toList();

  final DragItem item = DragItem(localData: paths);
  // text/uri-list is what other applications read on drop; plain text is
  // a readable fallback for apps that don't handle uri lists.
  item.add(_fileUriListFormat(paths.map(Uri.file).toList()));
  item.add(Formats.plainText(paths.join('\n')));
  return item;
}

/// Reconstructs dropped entries from an in-app drag session's local data.
/// Size/mtime are not needed for move/copy decisions, only paths.
List<rust.FileEntry> entriesFromLocalData(Object? localData) {
  if (localData is! List) return const <rust.FileEntry>[];
  return localData
      .whereType<String>()
      .map(entryFromPath)
      .toList(growable: false);
}

rust.FileEntry entryFromPath(String path) {
  final bool isDirectory = Directory(path).existsSync();
  return rust.FileEntry(
    name: p.basename(path),
    path: path,
    isDirectory: isDirectory,
    isFile: !isDirectory,
    sizeBytes: BigInt.zero,
    modifiedSeconds: 0,
  );
}

class _EntryDragWrapperState extends State<_EntryDragWrapper> {
  bool _dropHovering = false;

  List<rust.FileEntry> _resolveEntries() =>
      widget.dragEntries?.call(widget.entry) ?? <rust.FileEntry>[widget.entry];

  Future<DragItem?> _provideDragItem(DragItemRequest request) =>
      buildEntryDragItem(_resolveEntries());

  List<rust.FileEntry> _internalEntries(DropSession session) =>
      entriesFromLocalData(
        session.items.isEmpty ? null : session.items.first.localData,
      );

  @override
  Widget build(BuildContext context) {
    final Widget source = DragItemWidget(
      dragItemProvider: _provideDragItem,
      allowedOperations: () => const <DropOperation>[
        DropOperation.copy,
        DropOperation.move,
      ],
      // Native drag image: the same "N items" chip the old Flutter
      // Draggable used as feedback.
      dragBuilder: (BuildContext context, Widget child) =>
          _EntryDragFeedback(entries: _resolveEntries()),
      child: DraggableWidget(child: widget.child),
    );

    if (!widget.entry.isDirectory ||
        widget.canDrop == null ||
        widget.onDrop == null) {
      return source;
    }

    // Empty formats = only accept drag sessions started inside this app,
    // same behavior as the previous Flutter-internal Draggable/DragTarget.
    return DropRegion(
      formats: const <DataFormat>[],
      hitTestBehavior: HitTestBehavior.opaque,
      onDropOver: (DropOverEvent event) {
        final List<rust.FileEntry> entries = _internalEntries(event.session);
        final bool accept =
            entries.isNotEmpty && widget.canDrop!(entries, widget.entry.path);
        if (accept != _dropHovering) {
          setState(() => _dropHovering = accept);
        }
        return accept ? DropOperation.move : DropOperation.none;
      },
      onDropLeave: (DropEvent event) {
        if (_dropHovering) setState(() => _dropHovering = false);
      },
      onPerformDrop: (PerformDropEvent event) async {
        if (!_dropHovering) return;
        final List<rust.FileEntry> entries = _internalEntries(event.session);
        if (entries.isEmpty || !widget.canDrop!(entries, widget.entry.path)) {
          return;
        }
        setState(() => _dropHovering = false);
        widget.onDrop!(entries, widget.entry.path);
      },
      child: Stack(
        children: [
          source,
          if (_dropHovering)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  decoration: BoxDecoration(
                    color: context.colors.selection.withValues(alpha: 0.32),
                    borderRadius: BorderRadius.circular(7),
                    border: Border.all(color: context.colors.selectionBorder),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _EntryDragFeedback extends StatelessWidget {
  const _EntryDragFeedback({required this.entries});

  final List<rust.FileEntry> entries;

  /// Badge height is fixed so the preview never jumps between files and
  /// folders or between one item and many; only the width follows the label.
  static const double _height = 22;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final String label = entries.length == 1
        ? entries.single.name
        : '${entries.length} items';

    // Outline in the sidebar-divider tone over a themed surface fill, so the
    // chip follows the active palette (and its light/dark variant) instead of
    // floating transparently over whatever is underneath.
    return Material(
      color: Colors.transparent,
      child: Container(
        height: _height,
        constraints: const BoxConstraints(maxWidth: 200),
        padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(
          color: colors.surfaceHigh,
          borderRadius: BorderRadius.circular(_height / 2),
          border: Border.all(color: colors.divider),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.35),
              blurRadius: 8,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Center(
          widthFactor: 1,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11,
              color: colors.textPrimary,
              height: 1.1,
            ),
          ),
        ),
      ),
    );
  }
}

class _EntryGlyph extends StatelessWidget {
  const _EntryGlyph({required this.entry});

  final rust.FileEntry entry;

  @override
  Widget build(BuildContext context) {
    if (entry.isFile && isRasterImageFile(entry.name)) {
      return ImageThumbnail(
        path: entry.path,
        width: 58,
        height: 58,
        fallback: FileGlyph(name: entry.name, width: 46, height: 58),
      );
    }

    if (entry.isFile && isAudioFile(entry.name)) {
      return MemoryThumbnail(
        load: () => albumArtFor(entry.path, entry.modifiedSeconds.toString()),
        cacheKey: '${entry.path}|${entry.modifiedSeconds}|album',
        width: 58,
        height: 58,
        fallback: ThemedIcon(
          iconNames: themedIconNamesFor(name: entry.name, isDirectory: false),
          size: 50,
          fallback: FileGlyph(name: entry.name),
        ),
      );
    }

    if (entry.isFile && isVideoFile(entry.name)) {
      return MemoryThumbnail(
        load: () => videoFrameFor(entry.path, entry.modifiedSeconds.toString()),
        cacheKey: '${entry.path}|${entry.modifiedSeconds}|video',
        width: 58,
        height: 58,
        fallback: ThemedIcon(
          iconNames: themedIconNamesFor(name: entry.name, isDirectory: false),
          size: 50,
          fallback: FileGlyph(name: entry.name),
        ),
      );
    }

    if (entry.isDirectory) {
      return ThemedIcon(
        iconNames: themedIconNamesFor(name: entry.name, isDirectory: true),
        size: 56,
        fallback: FolderGlyph(),
      );
    }

    return ThemedIcon(
      iconNames: themedIconNamesFor(name: entry.name, isDirectory: false),
      size: 50,
      fallback: FileGlyph(name: entry.name),
    );
  }
}

class _EntryMiniIcon extends StatelessWidget {
  const _EntryMiniIcon({required this.entry});

  final rust.FileEntry entry;

  @override
  Widget build(BuildContext context) {
    if (entry.isDirectory) {
      return Align(
        alignment: Alignment.centerLeft,
        child: ThemedIcon(
          iconNames: themedIconNamesFor(name: entry.name, isDirectory: true),
          size: 15,
          fallback: Icon(Icons.folder, size: 15, color: context.colors.folder),
        ),
      );
    }

    final Color color = fileColorFor(entry.name, context.colors);

    if (isRasterImageFile(entry.name)) {
      return Align(
        alignment: Alignment.centerLeft,
        child: ImageThumbnail(
          path: entry.path,
          width: 15,
          height: 15,
          fallback: Icon(Icons.description_outlined, size: 15, color: color),
        ),
      );
    }

    if (isAudioFile(entry.name)) {
      return Align(
        alignment: Alignment.centerLeft,
        child: MemoryThumbnail(
          load: () => albumArtFor(entry.path, entry.modifiedSeconds.toString()),
          cacheKey: '${entry.path}|${entry.modifiedSeconds}|album',
          width: 15,
          height: 15,
          fallback: ThemedIcon(
            iconNames: themedIconNamesFor(name: entry.name, isDirectory: false),
            size: 15,
            fallback: Icon(Icons.description_outlined, size: 15, color: color),
          ),
        ),
      );
    }

    if (isVideoFile(entry.name)) {
      return Align(
        alignment: Alignment.centerLeft,
        child: MemoryThumbnail(
          load: () =>
              videoFrameFor(entry.path, entry.modifiedSeconds.toString()),
          cacheKey: '${entry.path}|${entry.modifiedSeconds}|video',
          width: 15,
          height: 15,
          fallback: ThemedIcon(
            iconNames: themedIconNamesFor(name: entry.name, isDirectory: false),
            size: 15,
            fallback: Icon(Icons.description_outlined, size: 15, color: color),
          ),
        ),
      );
    }

    return Align(
      alignment: Alignment.centerLeft,
      child: ThemedIcon(
        iconNames: themedIconNamesFor(name: entry.name, isDirectory: false),
        size: 15,
        fallback: Icon(Icons.description_outlined, size: 15, color: color),
      ),
    );
  }
}
