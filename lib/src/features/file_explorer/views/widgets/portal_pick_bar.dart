import 'dart:async';
import 'dart:io';

import 'package:defile/src/rust/api/file_entry.dart' as rust;
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:pointer_interceptor/pointer_interceptor.dart';
import 'package:window_manager/window_manager.dart';

import '../../../../theme/app_theme.dart';
import '../../controllers/explorer_tabs_controller.dart';
import '../../controllers/file_explorer_controller.dart';
import '../../controllers/portal_pick_controller.dart';
import '../../services/portal_file_chooser_service.dart';
import '../../utils/app_dialog_route.dart';
import '../../utils/formatters.dart';
import 'app_button.dart';
import 'app_dialog.dart';
import 'hover_region.dart';

/// Top dialog titlebar shown exclusively while a portal FileChooser request
/// is active. Replaces the app's tab strip and window controls so the window
/// reads as a dedicated system file chooser dialog.
class PortalPickHeader extends StatelessWidget {
  const PortalPickHeader({super.key});

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final PortalPickController picker = Get.find<PortalPickController>();
      final int count = picker.queue.length;
      if (count == 0) return const SizedBox.shrink();

      final PortalPickRequest request = picker.queue.last;
      final colors = context.colors;
      // Same flat tone as the sidebar.
      final Color headerBg = colors.sidebar;
      final String appLabel = _formatAppLabel(request.appId);
      final FileExplorerController? explorer =
          Get.isRegistered<ExplorerTabsController>()
          ? Get.find<ExplorerTabsController>().focusedController
          : null;

      return DragToMoveArea(
        child: Container(
          height: 46,
          // No right inset: the New folder action sits flush to the edge.
          padding: const EdgeInsets.only(left: 14),
          decoration: BoxDecoration(
            color: headerBg,
            border: Border(bottom: BorderSide(color: colors.divider)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: colors.accent.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(
                          color: colors.accent.withValues(alpha: 0.30),
                        ),
                      ),
                      child: Icon(
                        request.saveMode
                            ? Icons.save_outlined
                            : request.isDirectoryMode
                            ? Icons.folder_open_outlined
                            : Icons.file_open_outlined,
                        size: 16,
                        color: colors.accent,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        request.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.textStrong,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (appLabel.isNotEmpty) ...[
                      const SizedBox(width: 10),
                      Tooltip(
                        message: request.appId,
                        child: _HeaderBadge(
                          icon: Icons.apps_rounded,
                          label: appLabel,
                          background: colors.chip,
                          border: colors.chipBorder,
                          foreground: colors.textLabel,
                        ),
                      ),
                    ],
                    if (request.multiple) ...[
                      const SizedBox(width: 6),
                      _HeaderBadge(
                        label: 'Multi-select',
                        background: colors.chip,
                        border: colors.chipBorder,
                        foreground: colors.textSecondary,
                      ),
                    ],
                    if (count > 1) ...[
                      const SizedBox(width: 6),
                      _HeaderBadge(
                        label: '$count pending',
                        background: colors.accent.withValues(alpha: 0.14),
                        border: colors.accent.withValues(alpha: 0.30),
                        foreground: colors.accent,
                      ),
                    ],
                  ],
                ),
              ),
              if (explorer != null)
                PointerInterceptor(
                  child: Obx(() {
                    final bool canCreate =
                        explorer.location.value == ExplorerLocation.directory;
                    return _HeaderIconButton(
                      icon: Icons.create_new_folder_outlined,
                      tooltip: 'New folder (Ctrl+Shift+N)',
                      onTap: canCreate
                          ? () => showAppDialog<void>(
                              builder: (_) => AppTextPromptDialog(
                                title: 'New folder',
                                labelText: 'Folder name',
                                hintText: 'Example: Projects',
                                confirmLabel: 'Create',
                                onSubmit: explorer.createDirectory,
                              ),
                            )
                          : null,
                    );
                  }),
                ),
            ],
          ),
        ),
      );
    });
  }
}

class _HeaderBadge extends StatelessWidget {
  const _HeaderBadge({
    required this.label,
    required this.background,
    required this.border,
    required this.foreground,
    this.icon,
  });

  final String label;
  final Color background;
  final Color border;
  final Color foreground;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 11.5, color: foreground),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: TextStyle(
              color: foreground,
              fontSize: 11,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

/// Compact hover-highlighted icon button used by the portal header. The
/// toolbar is hidden in portal mode, so the header carries "New folder".
class _HeaderIconButton extends StatelessWidget {
  const _HeaderIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final bool enabled = onTap != null;
    return Tooltip(
      message: tooltip,
      child: HoverRegion(
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        builder: (context, hovered) {
          final colors = context.colors;
          return GestureDetector(
            onTap: onTap,
            child: Container(
              width: 30,
              height: 28,
              decoration: BoxDecoration(
                color: hovered && enabled ? colors.hover : Colors.transparent,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Icon(
                icon,
                size: 17,
                color: enabled ? colors.textSecondary : colors.textFaint,
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Bottom action footer shown while a portal FileChooser request is active.
/// Houses either the Save File name entry + destination readout or the live
/// selection summary, paired with the Cancel and Confirm actions.
class PortalPickBar extends StatelessWidget {
  const PortalPickBar({super.key});

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final PortalPickController picker = Get.find<PortalPickController>();
      if (picker.queue.isEmpty) return const SizedBox.shrink();

      final PortalPickRequest request = picker.queue.last;
      final colors = context.colors;

      final FileExplorerController? explorer =
          Get.isRegistered<ExplorerTabsController>()
          ? Get.find<ExplorerTabsController>().focusedController
          : null;

      return Material(
        color: colors.panel,
        child: Container(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: colors.divider)),
          ),
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 11),
          child: Row(
            children: [
              Expanded(
                child: request.saveMode
                    ? _SaveFooterControls(
                        picker: picker,
                        request: request,
                        explorer: explorer,
                      )
                    : _OpenSelectionSummary(
                        request: request,
                        explorer: explorer,
                      ),
              ),
              const SizedBox(width: 14),
              PointerInterceptor(
                child: AppButton(label: 'Cancel', onTap: picker.cancelVisible),
              ),
              const SizedBox(width: 8),
              PointerInterceptor(
                child: _ConfirmButton(
                  label: request.actionLabel,
                  icon: request.saveMode
                      ? Icons.save_outlined
                      : Icons.check_rounded,
                  onTap: picker.confirm,
                ),
              ),
            ],
          ),
        ),
      );
    });
  }
}

class _SaveFooterControls extends StatelessWidget {
  const _SaveFooterControls({
    required this.picker,
    required this.request,
    required this.explorer,
  });

  final PortalPickController picker;
  final PortalPickRequest request;
  final FileExplorerController? explorer;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final colors = context.colors;
      final String rawDir =
          explorer?.currentPath.value ?? request.currentFolder ?? '';
      final String folderLabel = _folderDisplayName(rawDir);

      return Row(
        children: [
          if (folderLabel.isNotEmpty) ...[
            Tooltip(
              message: rawDir,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                decoration: BoxDecoration(
                  color: colors.chip,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: colors.chipBorder),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.folder_outlined, size: 14, color: colors.folder),
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 160),
                      child: Text(
                        folderLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.textLabel,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 10),
          ],
          Text(
            'Name',
            style: TextStyle(
              color: colors.textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: PointerInterceptor(
                child: _SaveNameField(picker: picker, request: request),
              ),
            ),
          ),
        ],
      );
    });
  }
}

class _OpenSelectionSummary extends StatelessWidget {
  const _OpenSelectionSummary({required this.request, required this.explorer});

  final PortalPickRequest request;
  final FileExplorerController? explorer;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final colors = context.colors;
      final List<rust.FileEntry> allSelected =
          explorer?.selection.toList() ?? const <rust.FileEntry>[];
      final List<rust.FileEntry> matching = request.isDirectoryMode
          ? allSelected
                .where((rust.FileEntry e) => Directory(e.path).existsSync())
                .toList()
          : allSelected
                .where((rust.FileEntry e) => File(e.path).existsSync())
                .toList();

      if (matching.isEmpty) {
        if (request.isDirectoryMode) {
          final String currentDir =
              explorer?.currentPath.value ?? request.currentFolder ?? '';
          final String dirName = _folderDisplayName(currentDir);
          return Row(
            children: [
              Icon(Icons.folder_outlined, size: 15, color: colors.folder),
              const SizedBox(width: 7),
              Text(
                'Current folder:',
                style: TextStyle(color: colors.textSecondary, fontSize: 12),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Tooltip(
                  message: currentDir,
                  child: Text(
                    dirName.isEmpty ? currentDir : dirName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.textStrong,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          );
        }

        final int totalItems = explorer?.visibleEntries.length ?? 0;
        final String prompt = request.multiple
            ? 'Select one or more files'
            : 'Select a file';
        return Row(
          children: [
            Icon(Icons.info_outline, size: 14, color: colors.textFaint),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                totalItems > 0 ? '$prompt  ·  $totalItems items' : prompt,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: colors.textSecondary, fontSize: 12),
              ),
            ),
          ],
        );
      }

      if (matching.length == 1) {
        final rust.FileEntry item = matching.first;
        return Row(
          children: [
            Flexible(
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: colors.selection.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(
                    color: colors.selectionBorder.withValues(alpha: 0.70),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      request.isDirectoryMode
                          ? Icons.folder_outlined
                          : Icons.insert_drive_file_outlined,
                      size: 14,
                      color: request.isDirectoryMode
                          ? colors.folder
                          : colors.accent,
                    ),
                    const SizedBox(width: 7),
                    Flexible(
                      child: Text(
                        item.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.textStrong,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    if (!item.isDirectory) ...[
                      const SizedBox(width: 8),
                      Text(
                        formatBytes(item.sizeBytes),
                        style: TextStyle(
                          color: colors.textSecondary,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        );
      }

      final String previewNames = matching
          .take(3)
          .map((rust.FileEntry e) => e.name)
          .join(', ');
      final String overflow = matching.length > 3
          ? ', +${matching.length - 3} more'
          : '';

      return Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
            decoration: BoxDecoration(
              color: colors.accent.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: colors.accent.withValues(alpha: 0.35)),
            ),
            child: Text(
              '${matching.length} selected',
              style: TextStyle(
                color: colors.accent,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              '$previewNames$overflow',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: colors.textSecondary, fontSize: 12),
            ),
          ),
        ],
      );
    });
  }
}

class _ConfirmButton extends StatefulWidget {
  const _ConfirmButton({
    required this.label,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final VoidCallback onTap;

  @override
  State<_ConfirmButton> createState() => _ConfirmButtonState();
}

class _ConfirmButtonState extends State<_ConfirmButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final Color base = colors.accent;
    final Color bg = _pressed
        ? Color.lerp(base, Colors.black, 0.14)!
        : _hovered
        ? Color.lerp(base, Colors.white, 0.10)!
        : base;
    final Color fg = base.computeLuminance() > 0.32
        ? const Color(0xFF141618)
        : Colors.white;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() {
        _hovered = false;
        _pressed = false;
      }),
      child: GestureDetector(
        onTapDown: (_) => setState(() => _pressed = true),
        onTapUp: (_) => setState(() => _pressed = false),
        onTapCancel: () => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(widget.icon, size: 15, color: fg),
              const SizedBox(width: 6),
              Text(
                widget.label,
                style: TextStyle(
                  color: fg,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The file-name entry for SaveFile requests. Stateful so typing does not
/// rebuild the bar; externally-set names (the request's suggested name on
/// present) are pushed into the field via [saveName].
class _SaveNameField extends StatefulWidget {
  const _SaveNameField({required this.picker, required this.request});

  final PortalPickController picker;
  final PortalPickRequest request;

  @override
  State<_SaveNameField> createState() => _SaveNameFieldState();
}

class _SaveNameFieldState extends State<_SaveNameField> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.picker.saveName.value,
  );
  StreamSubscription<String>? _saveNameSub;

  @override
  void initState() {
    super.initState();
    _saveNameSub = widget.picker.saveName.listen((String value) {
      if (!mounted || _controller.text == value) return;
      _controller.text = value;
    });
  }

  @override
  void dispose() {
    _saveNameSub?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return CallbackShortcuts(
      bindings: <ShortcutActivator, VoidCallback>{
        const SingleActivator(LogicalKeyboardKey.escape):
            widget.picker.cancelVisible,
      },
      child: TextField(
        controller: _controller,
        onChanged: widget.picker.saveName.call,
        onSubmitted: (_) => widget.picker.confirm(),
        style: TextStyle(fontSize: 12.5, color: colors.textPrimary),
        decoration: InputDecoration(
          isDense: true,
          filled: true,
          fillColor: colors.input,
          hintText: 'File name',
          hintStyle: TextStyle(fontSize: 12.5, color: colors.textFaint),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 8,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
            borderSide: BorderSide(color: colors.inputBorder),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
            borderSide: BorderSide(color: colors.inputBorder),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(6),
            borderSide: BorderSide(color: colors.accent),
          ),
        ),
      ),
    );
  }
}

String _formatAppLabel(String rawAppId) {
  String cleaned = rawAppId.trim();
  if (cleaned.isEmpty) return '';
  if (cleaned.endsWith('.desktop')) {
    cleaned = cleaned.substring(0, cleaned.length - '.desktop'.length);
  }
  if (cleaned.contains('.')) {
    cleaned = cleaned.split('.').last;
  }
  if (cleaned.isEmpty) return '';
  if (cleaned == cleaned.toLowerCase()) {
    return cleaned[0].toUpperCase() + cleaned.substring(1);
  }
  return cleaned;
}

String _folderDisplayName(String path) {
  final String normalized = p.normalize(path);
  if (normalized.isEmpty || normalized == '.') return '';
  final String base = p.basename(normalized);
  return base.isEmpty ? normalized : base;
}
