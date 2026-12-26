import 'dart:async';
import 'dart:io';

import 'package:defile/src/rust/api/file_entry.dart' as rust;
import 'package:get/get.dart';
import 'package:path/path.dart' as p;

import '../services/portal_file_chooser_service.dart';
import '../utils/app_toast.dart';
import 'explorer_tabs_controller.dart';

/// Drives the dedicated on-demand "portal picker" window launched via
/// `defile --portal-pick <socket>`. The explorer itself is reused for browsing
/// and selecting; this controller tracks the active request and forwards the
/// final selection back to `defile-portal` over IPC before exiting.
class PortalPickController extends GetxController {
  /// Requests waiting for an answer. In on-demand picker mode there is a
  /// single active request for the lifetime of the process.
  final RxList<PortalPickRequest> queue = <PortalPickRequest>[].obs;

  /// File name typed for the visible SaveFile request. Prefilled from the
  /// request's suggested name.
  final RxString saveName = ''.obs;

  /// The request whose picker UI is currently shown. Only meaningful when
  /// read inside an Obx that also reads [queue] — it is not reactive
  /// itself, the queue is.
  PortalPickRequest? get visible => queue.isEmpty ? null : queue.last;

  /// Loads the initial request before the first frame renders.
  void loadInitialRequest(PortalPickRequest request) {
    queue.assignAll(<PortalPickRequest>[request]);
    saveName.value = request.suggestedName ?? '';
  }

  /// Removes a settled request from the queue.
  void dismiss(PortalPickRequest request) {
    queue.remove(request);
    if (queue.isEmpty) {
      saveName.value = '';
    }
  }

  /// Confirms the visible request with the selection of the focused tab.
  Future<void> confirm() async {
    final PortalPickRequest? request = visible;
    if (request == null) return;

    final List<String> paths = <String>[];
    if (Get.isRegistered<ExplorerTabsController>()) {
      final explorer = Get.find<ExplorerTabsController>().focusedController;

      if (request.saveMode) {
        String currentDir = explorer.currentPath.value;
        if (currentDir.isEmpty || !Directory(currentDir).existsSync()) {
          currentDir = request.currentFolder ?? explorer.homePath.value;
        }
        if (currentDir.isEmpty || !Directory(currentDir).existsSync()) {
          currentDir = Platform.environment['HOME'] ?? '/';
        }

        final String name = saveName.value.trim();
        if (name.isEmpty ||
            name == '.' ||
            name == '..' ||
            name.contains('/') ||
            name.contains('\\')) {
          showAppToast(
            title: request.title,
            message: 'Enter a valid file name first.',
            variant: AppToastVariant.info,
          );
          return;
        }
        final String target = p.join(currentDir, name);
        if (Directory(target).existsSync()) {
          showAppToast(
            title: request.title,
            message: '"$name" is a folder — pick a file name.',
            variant: AppToastVariant.info,
          );
          return;
        }
        paths.add(target);
      } else if (request.isDirectoryMode) {
        final List<String> dirs = explorer.selectedPaths
            .where((String path) => Directory(path).existsSync())
            .toList();
        if (dirs.isNotEmpty) {
          paths.addAll(dirs);
        } else if (Directory(explorer.currentPath.value).existsSync()) {
          paths.add(explorer.currentPath.value);
        } else if (request.currentFolder != null &&
            Directory(request.currentFolder!).existsSync()) {
          paths.add(request.currentFolder!);
        }
      } else {
        paths.addAll(
          explorer.selectedPaths.where(
            (String path) => File(path).existsSync(),
          ),
        );
      }
    }

    if (paths.isEmpty) {
      showAppToast(
        title: request.title,
        message: request.saveMode
            ? 'Choose a save location first.'
            : request.isDirectoryMode
            ? 'Select a folder first.'
            : 'Select a file first.',
        variant: AppToastVariant.info,
      );
      return;
    }

    await Get.find<PortalFileChooserService>().completeRequest(
      request,
      request.multiple ? paths : paths.sublist(0, 1),
    );
  }

  /// Double-click on an entry while a picker is open acts as the dialog's
  /// confirm button: a file confirms an open-file request or a save-as
  /// overwrite. Double-clicking a folder always navigates into it. Returns
  /// false when no picker is active or the entry type does not match the
  /// request, so the caller falls back to normal navigation.
  Future<bool> tryConfirmWithEntry(rust.FileEntry entry) async {
    final PortalPickRequest? request = visible;
    if (request == null) return false;

    final bool isDir = Directory(entry.path).existsSync();
    // Double-clicking a directory should always navigate into it.
    if (isDir) return false;

    // A file cannot confirm a directory-picker request.
    if (request.isDirectoryMode) return false;

    if (request.saveMode) {
      saveName.value = entry.name;
    }

    await Get.find<PortalFileChooserService>().completeRequest(
      request,
      <String>[entry.path],
    );
    return true;
  }

  /// Cancels the visible request.
  Future<void> cancelVisible() async {
    final PortalPickRequest? request = visible;
    if (request == null) return;
    await Get.find<PortalFileChooserService>().cancelRequest(request);
  }

  /// Cancels every queued request so closing the window never leaves a caller
  /// waiting for a reply.
  Future<void> cancelAll() async {
    final List<PortalPickRequest> pending = queue.toList();
    final PortalFileChooserService service =
        Get.find<PortalFileChooserService>();
    for (final PortalPickRequest request in pending) {
      await service.cancelRequest(request);
    }
  }
}
