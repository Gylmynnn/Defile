import 'dart:async' show Timer, unawaited;
import 'dart:io' as io;

import 'package:defile/src/features/file_explorer/services/drive_service.dart';
import 'package:defile/src/features/file_explorer/services/file_system_service.dart';

import '../utils/app_toast.dart';
import '../utils/file_types.dart';
import '../utils/overwrite_prompt.dart';
import '../utils/transfer_progress.dart';

import 'package:defile/src/rust/api/file_entry.dart' as rust;
import 'package:defile/src/rust/api/system.dart' as rust_system;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;

import 'explorer_tabs_controller.dart';

part 'explorer_columns.dart';
part 'explorer_navigation.dart';
part 'explorer_operations.dart';
part 'explorer_search.dart';
part 'explorer_selection.dart';

enum ExplorerViewMode { grid, list, compact, columns }

enum ExplorerLocation { directory, recent, trash }

/// Sort key applied to the visible entry list. Folders always stay grouped
/// ahead of files; the field only orders items inside each group.
enum ExplorerSortField { name, size, modified, type }

class FileExplorerController extends GetxController {
  FileExplorerController(
    this.fileSystemService, {
    this.initialPath,
    this.initialLocation,
  });

  final FileSystemService fileSystemService;

  /// Directory a freshly created tab should open instead of Home.
  final String? initialPath;

  /// Specific view location (e.g. recent or trash).
  final ExplorerLocation? initialLocation;

  final RxString homePath = ''.obs;
  final RxString currentPath = ''.obs;
  final RxList<rust.FileEntry> entries = <rust.FileEntry>[].obs;
  final RxList<rust_system.Place> places = <rust_system.Place>[].obs;
  final RxList<rust_system.Place> quickPlaces = <rust_system.Place>[].obs;
  final RxList<rust_system.Place> folderPlaces = <rust_system.Place>[].obs;
  final RxList<rust_system.Place> drivePlaces = <rust_system.Place>[].obs;
  final RxMap<String, rust_system.DiskUsage> driveUsages =
      <String, rust_system.DiskUsage>{}.obs;
  final Rxn<rust_system.DiskUsage> diskUsage = Rxn();

  /// Guards asynchronous place loads against out-of-order completion.
  int _placesGeneration = 0;

  /// Drive watcher shared with the app; when registered its [revision] tells
  /// this tab to re-merge places so a plucked/unplugged stick updates Drives.
  DriveService? _driveService;
  Worker? _driveRevisionWorker;

  int _entriesRevision = 0;
  int _directoryLoadGeneration = 0;
  bool _systemStateSeeded = false;
  List<rust.FileEntry>? _visibleCache;
  int _visibleCacheRevision = -1;
  ExplorerLocation? _visibleCacheLocation;
  String? _visibleCacheQuery;
  bool? _visibleCacheHidden;
  ExplorerSortField? _visibleCacheSort;
  bool? _visibleCacheAscending;

  List<String>? _breadcrumbsCache;
  String? _breadcrumbsKey;

  final RxBool isLoading = false.obs;
  final RxnString errorMessage = RxnString();
  final Rx<ExplorerLocation> location = ExplorerLocation.directory.obs;

  final Rx<ExplorerViewMode> viewMode = ExplorerViewMode.grid.obs;

  /// Miller-columns layout state: the left column lists the parent folder and
  /// the right column previews the selected folder. Both are loaded lazily and
  /// stay empty while another layout is active.
  final RxList<rust.FileEntry> columnParentEntries = <rust.FileEntry>[].obs;
  final RxList<rust.FileEntry> columnPreviewEntries = <rust.FileEntry>[].obs;
  final RxString columnPreviewPath = ''.obs;
  int _columnParentGeneration = 0;
  int _columnPreviewGeneration = 0;

  /// Raw (unfiltered) side-pane listings and the paths they were read from,
  /// so sort / dot-file toggles re-filter without re-reading the filesystem.
  /// The map is a small LRU shared by both side panes: switching back and
  /// forth between siblings resolves from here instead of hitting the disk.
  final Map<String, _ColumnListing> _columnListings =
      <String, _ColumnListing>{};
  String _columnParentShownPath = '';
  String _columnPreviewShownPath = '';

  /// File the Miller-columns preview pane is showing, or null when it is
  /// showing a folder's contents (or nothing). A selected/clicked file previews
  /// here instead of opening straight away.
  final Rxn<rust.FileEntry> columnPreviewFile = Rxn<rust.FileEntry>();

  /// Coalesces cursor moves into at most one preview listing per tick; a held
  /// arrow key or a band-select must not storm the filesystem.
  Timer? _columnPreviewDebounce;
  static const Duration _columnPreviewDebounceDelay = Duration(
    milliseconds: 60,
  );
  static const int _columnListingCacheMax = 32;

  final RxBool showSidebar = true.obs;
  final RxBool isSearching = false.obs;
  final RxString searchQuery = ''.obs;

  /// True while the location bar is in type-a-path mode (`Ctrl+L`).
  final RxBool isEditingPath = false.obs;

  /// Listing order and dot-file visibility, persisted across restarts. Defaults
  /// mirror the long-standing behavior: name ascending, hidden items shown.
  final Rx<ExplorerSortField> sortField = ExplorerSortField.name.obs;
  final RxBool sortAscending = true.obs;
  final RxBool showHidden = true.obs;

  final RxList<rust.FileEntry> selection = <rust.FileEntry>[].obs;
  final RxSet<String> selectedPaths = <String>{}.obs;
  final RxnString selectionAnchor = RxnString();
  List<rust.FileEntry> _selectionSnapshot = const <rust.FileEntry>[];

  List<rust.FileEntry> get selectionSnapshot => _selectionSnapshot;
  final RxList<rust.FileEntry> _localClipboardEntries = <rust.FileEntry>[].obs;
  final RxBool _localClipboardIsCut = false.obs;
  final RxString terminal = ''.obs;
  final RxList<String> availableTerminals = <String>[].obs;

  final Rxn<rust.FileEntry> previewFile = Rxn();

  /// Reversible actions (rename/move/trash) applied with `Ctrl+Z`, newest last.
  final List<UndoEntry> _localUndoStack = <UndoEntry>[];

  RxList<rust.FileEntry> get clipboardEntries =>
      Get.isRegistered<ExplorerTabsController>()
      ? Get.find<ExplorerTabsController>().clipboardEntries
      : _localClipboardEntries;

  RxBool get clipboardIsCut => Get.isRegistered<ExplorerTabsController>()
      ? Get.find<ExplorerTabsController>().clipboardIsCut
      : _localClipboardIsCut;

  List<UndoEntry> get _undoStack => Get.isRegistered<ExplorerTabsController>()
      ? Get.find<ExplorerTabsController>().undoStack
      : _localUndoStack;

  bool get canUndo => _undoStack.isNotEmpty;

  /// Whether THIS pane's own preview panel is open (split view). Independent
  /// per tab; the global preview toggle lives in the ThemeService.
  final RxBool panePreviewEnabled = false.obs;

  /// Per-pane preview sizes (split view) so resizing one pane's preview does
  /// not move the other's.
  final RxDouble panePreviewWidth = 320.0.obs;
  final RxDouble panePreviewHeight = 170.0.obs;

  final RxList<String> pathHistory = <String>[].obs;
  final RxList<String> forwardHistory = <String>[].obs;

  /// Search-field focus node. Its key handler (installed in [onInit])
  /// intercepts `/` and `Esc` while the field is focused so the toggle/close
  /// keys are consumed here instead of being inserted into the query text.
  final FocusNode searchFocusNode = FocusNode();
  final FocusNode keyboardFocusNode = FocusNode();

  /// Path-like search (`.config/nvim`). Results resolve asynchronously; the
  /// version counter lets `Obx` views rebuild when they land.
  final RxInt _pathSearchVersion = 0.obs;
  List<rust.FileEntry>? _pathSearchResults;
  Timer? _pathSearchTimer;
  int _pathSearchGeneration = 0;

  /// Ancestor directories expanded per path-search level, and the result
  /// ceiling, so a loose pattern (e.g. `e/t`) cannot explode into work.
  static const int _pathSearchMaxExpand = 128;
  static const int _pathSearchMaxResults = 500;
  static const Duration _pathSearchDebounce = Duration(milliseconds: 120);

  @override
  void onInit() {
    super.onInit();
    searchFocusNode.onKeyEvent = _handleSearchKey;
    ever(entries, (_) {
      _entriesRevision++;
      _visibleCache = null;
      schedulePathSearch();
    });
    ever(selection, (List<rust.FileEntry> selected) {
      _selectionSnapshot = List<rust.FileEntry>.unmodifiable(selected);
      selectedPaths.assignAll(selected.map((entry) => entry.path));
      scheduleColumnPreview();
    });
    ever(places, (_) => _splitPlaces());
    _watchDrives();
    _bootstrap();
  }

  /// Subscribes to the shared [DriveService] so plugged/unplugged media
  /// refreshes the sidebar without waiting for a manual refresh.
  void _watchDrives() {
    if (!Get.isRegistered<DriveService>()) return;

    _driveService = Get.find<DriveService>();
    _driveRevisionWorker = ever<int>(_driveService!.revision, (_) {
      unawaited(_loadPlaces());
    });
  }

  @override
  void onClose() {
    _directoryLoadGeneration++;
    _placesGeneration++;
    _columnParentGeneration++;
    _columnPreviewGeneration++;
    _pathSearchGeneration++;
    _driveRevisionWorker?.dispose();
    _pathSearchTimer?.cancel();
    _columnPreviewDebounce?.cancel();
    _columnListings.clear();
    _visibleCache = null;
    _breadcrumbsCache = null;
    _localClipboardEntries.clear();
    _localUndoStack.clear();
    searchFocusNode.dispose();
    keyboardFocusNode.dispose();
    super.onClose();
  }

  /// Splits [places] into the sidebar sections (quick access, folders, drives).
  void _splitPlaces() {
    quickPlaces.assignAll(
      places.where(
        (place) =>
            place.kind != rust_system.PlaceKind.folder &&
            place.kind != rust_system.PlaceKind.drive,
      ),
    );
    folderPlaces.assignAll(
      places.where((place) => place.kind == rust_system.PlaceKind.folder),
    );
    drivePlaces.assignAll(
      places.where((place) => place.kind == rust_system.PlaceKind.drive),
    );
  }

  /// Copies shared system data (paths, places, drive usage and terminal
  /// settings) from [source] so a freshly opened tab does not repeat the
  /// expensive filesystem discovery every tab otherwise performs.
  ///
  /// Only seeds when [source] has finished listing its places, otherwise the
  /// new tab loads its own data so the sidebar is never left empty.
  void seedSystemState(FileExplorerController source) {
    if (source.places.isEmpty) return;

    _systemStateSeeded = true;

    if (source.homePath.value.isNotEmpty) {
      homePath.value = source.homePath.value;
    }
    places.assignAll(source.places);
    _splitPlaces();
    driveUsages.assignAll(source.driveUsages);
    availableTerminals.assignAll(source.availableTerminals);
    terminal.value = source.terminal.value;
    sortField.value = source.sortField.value;
    sortAscending.value = source.sortAscending.value;
    showHidden.value = source.showHidden.value;
  }

  /// Loads system-wide data shared by every tab: places (with drive usage)
  /// and terminal settings.
  Future<void> _loadSharedSystemState() {
    return Future.wait([
      _loadPlaces(),
      _loadTerminalSettings(),
      _loadViewSettings(),
    ]);
  }

  Future<void> _bootstrap() async {
    if (homePath.value.isEmpty) {
      try {
        homePath.value = rust_system.getHomeDirectory();
      } catch (_) {
        homePath.value = '/';
      }
    }

    // Seeded tabs reuse the system state of the tab they were opened from.
    final Future<void> systemState = _systemStateSeeded
        ? Future.value()
        : _loadSharedSystemState();

    if (initialLocation == ExplorerLocation.recent) {
      await systemState;
      await showRecent();
    } else if (initialLocation == ExplorerLocation.trash) {
      await systemState;
      await showTrash();
    } else {
      await Future.wait([
        loadDirectory(initialPath ?? homePath.value),
        systemState,
      ]);
    }
  }

  /// Short label shown on the tab strip.
  String get tabTitle {
    switch (location.value) {
      case ExplorerLocation.recent:
        return 'Recents';
      case ExplorerLocation.trash:
        return 'Trash';
      case ExplorerLocation.directory:
        if (currentPath.value.isEmpty) return 'Home';
        if (currentPath.value == homePath.value) return 'Home';

        final String base = p.basename(currentPath.value);
        if (base.startsWith('mtp:')) {
          for (final place in drivePlaces) {
            if (place.path == currentPath.value) return place.label;
          }
          return 'Phone';
        }
        return base.isEmpty ? currentPath.value : base;
    }
  }

  List<rust.FileEntry> get visibleEntries {
    // Always touch `entries` so any enclosing Obx subscribes to directory
    // updates even when the memoized listing (or path-search result) hits.
    entries.length;

    final String query = searchQuery.value.trim().toLowerCase();

    // Path-like queries resolve asynchronously. Touching the version counter
    // here keeps the surrounding Obx subscribed so the view refreshes when
    // results land (or when a stale set is cleared).
    if (planPathSearch(query) != null) {
      _pathSearchVersion.value;
      return _pathSearchResults ?? const <rust.FileEntry>[];
    }

    final ExplorerLocation loc = location.value;
    final bool hidden = showHidden.value;
    final ExplorerSortField field = sortField.value;
    final bool ascending = sortAscending.value;

    if (_visibleCache != null &&
        _visibleCacheRevision == _entriesRevision &&
        _visibleCacheLocation == loc &&
        _visibleCacheQuery == query &&
        _visibleCacheHidden == hidden &&
        _visibleCacheSort == field &&
        _visibleCacheAscending == ascending) {
      return _visibleCache!;
    }

    List<rust.FileEntry> result = query.isEmpty
        ? List<rust.FileEntry>.of(entries)
        : entries
              .where((entry) => entry.name.toLowerCase().contains(query))
              .toList();

    // Recents keep the order the system history provides; sorting and the
    // dot-file filter apply to real directory listings (including Trash).
    if (loc != ExplorerLocation.recent) {
      if (!hidden) {
        result = result.where((entry) => !entry.name.startsWith('.')).toList();
      }
      result = _sortedEntries(result, field, ascending);
    }

    _visibleCache = result;
    _visibleCacheRevision = _entriesRevision;
    _visibleCacheLocation = loc;
    _visibleCacheQuery = query;
    _visibleCacheHidden = hidden;
    _visibleCacheSort = field;
    _visibleCacheAscending = ascending;
    return result;
  }

  /// Orders [source] by [field]/[ascending], keeping folders ahead of files so
  /// the directory tree stays scannable regardless of the chosen key.
  static List<rust.FileEntry> _sortedEntries(
    List<rust.FileEntry> source,
    ExplorerSortField field,
    bool ascending,
  ) {
    final List<rust.FileEntry> result = List<rust.FileEntry>.of(source);

    int compare(rust.FileEntry a, rust.FileEntry b) {
      if (a.isDirectory != b.isDirectory) {
        return a.isDirectory ? -1 : 1;
      }

      final int order;
      switch (field) {
        case ExplorerSortField.name:
          order = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        case ExplorerSortField.size:
          order = a.sizeBytes.compareTo(b.sizeBytes);
        case ExplorerSortField.modified:
          order = a.modifiedSeconds.compareTo(b.modifiedSeconds);
        case ExplorerSortField.type:
          final String typeA = a.isDirectory
              ? ''
              : p.extension(a.name).toLowerCase();
          final String typeB = b.isDirectory
              ? ''
              : p.extension(b.name).toLowerCase();
          order = typeA != typeB
              ? typeA.compareTo(typeB)
              : a.name.toLowerCase().compareTo(b.name.toLowerCase());
      }

      return ascending ? order : -order;
    }

    result.sort(compare);
    return result;
  }
}
