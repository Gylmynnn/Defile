import 'dart:async';
import 'dart:io';

import 'package:defile/src/features/file_explorer/bindings/file_explorer_binding.dart';
import 'package:defile/src/features/file_explorer/controllers/explorer_tabs_controller.dart';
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

class _PortalBackendWindowListener extends WindowListener {
  @override
  void onWindowClose() async {
    if (Get.isRegistered<PortalPickController>()) {
      final PortalPickController picker = Get.find<PortalPickController>();
      picker.markWindowUnwanted();
      if (picker.queue.isNotEmpty) {
        await picker.cancelAll();
        return;
      }
    }
    await windowManager.hide();
  }

  @override
  void onWindowEvent(String eventName) {
    if (eventName != 'show') return;
    if (!Get.isRegistered<PortalPickController>()) return;
    final PortalPickController picker = Get.find<PortalPickController>();
    if (picker.queue.isNotEmpty || picker.windowWanted) return;
    windowManager.hide();
  }
}

Future<void> main(List<String> args) async {
  ProcessSignal.sigterm.watch().listen((ProcessSignal _) => exit(0));
  WidgetsFlutterBinding.ensureInitialized();
  PaintingBinding.instance.imageCache.maximumSizeBytes = 16 << 20;
  PaintingBinding.instance.imageCache.maximumSize = 60;
  final bool portalBackend = args.contains('--dbus-portal');
  final PortalFileChooserService fileChooser = PortalFileChooserService();
  final FileManager1Service fileManager = FileManager1Service();

  final List<dynamic> initResults = await Future.wait<dynamic>(
    <Future<dynamic>>[
      RustLib.init(),
      windowManager.ensureInitialized(),
      fileManager.start(),
      fileChooser.start(),
    ],
  );

  final bool fileChooserClaimed = initResults[3] as bool;
  Get.put(
    PortalPickController(
      idleExitAfter: portalBackend
          ? Duration(
              seconds:
                  int.tryParse(
                    Platform.environment['DEFILE_PORTAL_IDLE_EXIT_SECS'] ?? '',
                  ) ??
                  300,
            )
          : null,
    ),
  );
  Get.put(fileChooser);
  if (portalBackend && !fileChooserClaimed) {
    exit(0);
  }

  ExplorerTabsController.launchPath = _resolveLaunchPath(args);

  final fontService = Get.put(FontService());
  final themeService = Get.put(ThemeService());
  final iconThemeService = Get.put(IconThemeService());

  await Future.wait(<Future<void>>[
    fontService.init(),
    themeService.init(),
    iconThemeService.init(),
  ]);

  final windowOptions = WindowOptions(
    titleBarStyle: TitleBarStyle.hidden,
    skipTaskbar: portalBackend,
  );

  if (portalBackend) {
    windowManager.addListener(_PortalBackendWindowListener());
  }

  await windowManager.waitUntilReadyToShow(windowOptions, () async {
    if (portalBackend) {
      await windowManager.setTitle('Defile — File Chooser');
      await windowManager.setPreventClose(true);
      await windowManager.hide();
      return;
    }
    await windowManager.show();
    await windowManager.focus();
  });

  FileExplorerBinding(autoMountDrives: !portalBackend).dependencies();
  await Get.find<WindowControlsService>().init();
  await Get.find<DriveService>().init();
  runApp(const RootApp());
  if (portalBackend) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      windowManager.hide();
    });
    unawaited(fileChooser.ensureFrontendWired());
  }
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
