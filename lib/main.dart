import 'dart:async';
import 'dart:io';

import 'package:defile/src/features/file_explorer/bindings/file_explorer_binding.dart';
import 'package:defile/src/features/file_explorer/controllers/explorer_tabs_controller.dart';
import 'package:defile/src/features/file_explorer/controllers/file_explorer_controller.dart';
import 'package:defile/src/features/file_explorer/controllers/portal_pick_controller.dart';
import 'package:defile/src/features/file_explorer/services/drive_service.dart';
import 'package:defile/src/features/file_explorer/services/file_manager1_service.dart';
import 'package:defile/src/features/file_explorer/services/font_service.dart';
import 'package:defile/src/features/file_explorer/services/icon_theme_service.dart';
import 'package:defile/src/features/file_explorer/services/portal_file_chooser_service.dart';
import 'package:defile/src/features/file_explorer/services/theme_service.dart';
import 'package:defile/src/features/file_explorer/services/window_controls_service.dart';
import 'package:defile/src/features/file_explorer/views/file_explorer_page.dart';
import 'package:defile/src/rust/frb_generated.dart';
import 'package:defile/src/theme/app_theme.dart';
import 'package:window_manager/window_manager.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

class _PortalPickWindowListener extends WindowListener {
  @override
  void onWindowClose() async {
    if (Get.isRegistered<PortalPickController>()) {
      await Get.find<PortalPickController>().cancelAll();
    }
    exit(0);
  }
}

Future<void> main(List<String> args) async {
  ProcessSignal.sigterm.watch().listen((ProcessSignal _) => exit(0));
  WidgetsFlutterBinding.ensureInitialized();
  PaintingBinding.instance.imageCache.maximumSizeBytes = 16 << 20;
  PaintingBinding.instance.imageCache.maximumSize = 60;

  final String? portalSocketPath = _resolvePortalSocketPath(args);
  if (portalSocketPath != null) {
    await _runPortalPicker(portalSocketPath);
    return;
  }

  final FileManager1Service fileManager = FileManager1Service();
  await Future.wait<dynamic>(<Future<dynamic>>[
    RustLib.init(),
    windowManager.ensureInitialized(),
    fileManager.start(),
  ]);

  Get.put(PortalPickController());
  Get.put(PortalFileChooserService());

  ExplorerTabsController.launchPath = _resolveLaunchPath(args);

  final fontService = Get.put(FontService());
  final themeService = Get.put(ThemeService());
  final iconThemeService = Get.put(IconThemeService());

  await Future.wait(<Future<void>>[
    fontService.init(),
    themeService.init(),
    iconThemeService.init(),
  ]);

  final windowOptions = WindowOptions(titleBarStyle: TitleBarStyle.hidden);

  await windowManager.waitUntilReadyToShow(windowOptions, () async {
    await windowManager.show();
    await windowManager.focus();
  });

  FileExplorerBinding().dependencies();
  await Get.find<WindowControlsService>().init();
  await Get.find<DriveService>().init();
  runApp(const RootApp());
}

/// Runs Defile solely as an on-demand file chooser dialog spawned by
/// `defile-portal`. Exits immediately once the user confirms, cancels, or
/// closes the window (or when the caller cancels over IPC).
Future<void> _runPortalPicker(String socketPath) async {
  final PortalFileChooserService fileChooser = PortalFileChooserService()
    ..onSettled = () => exit(0);

  final PortalPickRequest? request = await fileChooser.connectIpc(
    socketPath,
    onRemoteClose: () => exit(0),
  );
  if (request == null) {
    exit(1);
  }

  await Future.wait<dynamic>(<Future<dynamic>>[
    RustLib.init(),
    windowManager.ensureInitialized(),
  ]);

  final PortalPickController picker = Get.put(PortalPickController())
    ..loadInitialRequest(request);
  Get.put(fileChooser);

  ExplorerTabsController.launchPath = request.currentFolder;

  final fontService = Get.put(FontService());
  final themeService = Get.put(ThemeService());
  final iconThemeService = Get.put(IconThemeService());

  await Future.wait(<Future<void>>[
    fontService.init(),
    themeService.init(),
    iconThemeService.init(),
  ]);

  windowManager.addListener(_PortalPickWindowListener());
  final windowOptions = WindowOptions(
    titleBarStyle: TitleBarStyle.hidden,
    skipTaskbar: true,
  );

  FileExplorerBinding(autoMountDrives: false).dependencies();
  if (Get.isRegistered<ExplorerTabsController>()) {
    Get.find<ExplorerTabsController>().focusedController.setViewMode(
      ExplorerViewMode.compact,
    );
  }

  await Get.find<WindowControlsService>().init();
  await Get.find<DriveService>().init();

  await windowManager.waitUntilReadyToShow(windowOptions, () async {
    // Keep the "File Chooser" token stable — compositor float rules match it.
    await windowManager.setTitle('${picker.visible?.title ?? 'File Chooser'} — File Chooser');
    await windowManager.setPreventClose(true);
    await windowManager.show();
    await windowManager.focus();
  });

  runApp(const RootApp());
}

String? _resolvePortalSocketPath(List<String> args) {
  for (int i = 0; i < args.length; i++) {
    final String arg = args[i];
    if (arg == '--portal-pick' && i + 1 < args.length) {
      final String path = args[i + 1].trim();
      return path.isEmpty ? null : path;
    }
    if (arg.startsWith('--portal-pick=')) {
      final String path = arg.substring('--portal-pick='.length).trim();
      return path.isEmpty ? null : path;
    }
  }
  return null;
}

String? _resolveLaunchPath(List<String> args) {
  for (final String arg in args) {
    if (arg.startsWith('-')) continue; 

    String path = arg;
    if (path.startsWith('file://')) {
      try {
        path = Uri.parse(path).toFilePath();
      } on FormatException {
        continue;
      }
    }
    if (path.isEmpty) continue;
    if (path.length > 1 && path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }

    if (Directory(path).existsSync()) return path;
    if (File(path).existsSync()) return File(path).parent.path;
  }
  return null;
}

class RootApp extends GetView<ThemeService> {
  const new({super.key});

  @override
  Widget build(BuildContext context) {
    final FontService fontService = Get.find<FontService>();

    return Obx(() {
      final String font = fontService.fontFamily.value;
      final palette = controller.palette;
      final accent = controller.accent;

      return MaterialApp(
        title: 'Defile',
        debugShowCheckedModeBanner: false,
        navigatorKey: Get.key,
        theme: AppTheme.dark(
          palette: palette,
          accentPreset: accent,
          fontFamily: font.isEmpty ? null : font,
        ),
        builder: (BuildContext context, Widget? child) => Obx(
          () => _UiScaler(
            scale: controller.uiScale.value,
            child: child ?? const SizedBox.shrink(),
          ),
        ),
        home: const FileExplorerPage(),
      );
    });
  }
}

class _UiScaler extends StatelessWidget {
  const new({required this.scale, required this.child});

  final double scale;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if ((scale - 1.0).abs() < 0.001) {
      return child;
    }

    final MediaQueryData mediaQuery = MediaQuery.of(context);
    final Size logicalSize = mediaQuery.size / scale;

    return MediaQuery(
      data: mediaQuery.copyWith(size: logicalSize),
      child: FittedBox(
        fit: BoxFit.fill,
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: logicalSize.width,
          height: logicalSize.height,
          child: child,
        ),
      ),
    );
  }
}
