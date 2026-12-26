import 'dart:convert';
import 'dart:io';

import 'package:defile/src/features/file_explorer/controllers/explorer_tabs_controller.dart';
import 'package:defile/src/features/file_explorer/controllers/file_explorer_controller.dart';
import 'package:defile/src/features/file_explorer/controllers/portal_pick_controller.dart';
import 'package:defile/src/features/file_explorer/services/favorites_service.dart';
import 'package:defile/src/features/file_explorer/services/file_system_service.dart';
import 'package:defile/src/features/file_explorer/services/portal_file_chooser_service.dart';
import 'package:defile/src/features/file_explorer/services/theme_service.dart';
import 'package:defile/src/features/file_explorer/services/window_controls_service.dart';
import 'package:defile/src/features/file_explorer/views/file_explorer_page.dart';
import 'package:defile/src/features/file_explorer/views/widgets/app_sidebar.dart';
import 'package:defile/src/features/file_explorer/views/widgets/explorer_status_bar.dart';
import 'package:defile/src/features/file_explorer/views/widgets/explorer_tab_bar.dart';
import 'package:defile/src/features/file_explorer/views/widgets/explorer_toolbar.dart';
import 'package:defile/src/features/file_explorer/views/widgets/portal_pick_bar.dart';
import 'package:defile/src/rust/api/file_entry.dart' as rust;
import 'package:defile/src/rust/api/system.dart' as rust_system;
import 'package:defile/src/theme/app_theme.dart';
import 'package:defile/src/theme/theme_palette.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class _FakeFs extends FileSystemService {
  @override
  Future<List<rust.FileEntry>> listDirectory(String path) async => const [];
}

Widget _themed(Widget child) {
  return MaterialApp(
    theme: AppTheme.dark(
      palette: AppPalettes.defile,
      accentPreset: AppAccents.amber,
    ),
    home: Scaffold(body: child),
  );
}

void main() {
  tearDown(Get.reset);

  test('PortalPickRequest strips GTK mnemonics and resolves title/action', () {
    final PortalPickRequest openReq = PortalPickRequest(
      handlePath: '/req/1',
      appId: 'org.mozilla.firefox',
      isDirectoryMode: false,
      multiple: true,
      acceptLabel: '_Upload',
      dialogTitle: 'Choose files to upload',
    );
    expect(openReq.title, 'Choose files to upload');
    expect(openReq.actionLabel, 'Upload');

    final PortalPickRequest saveReq = PortalPickRequest(
      handlePath: '/req/2',
      appId: '',
      isDirectoryMode: false,
      multiple: false,
      acceptLabel: '',
      saveMode: true,
    );
    expect(saveReq.title, 'Save File');
    expect(saveReq.actionLabel, 'Save');

    final PortalPickRequest dirReq = PortalPickRequest(
      handlePath: '/req/3',
      appId: '',
      isDirectoryMode: true,
      multiple: false,
      acceptLabel: '',
    );
    expect(dirReq.title, 'Select Folder');
    expect(dirReq.actionLabel, 'Select Folder');
  });

  test('PortalFileChooserService IPC round-trip completes and handles close', () async {
    final Directory tempDir = Directory.systemTemp.createTempSync(
      'defile_portal_ipc_',
    );
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    final String socketPath = '${tempDir.path}/portal.sock';
    final ServerSocket server = await ServerSocket.bind(
      InternetAddress(socketPath, type: InternetAddressType.unix),
      0,
    );
    addTearDown(server.close);

    final Future<String> serverReply = () async {
      final Socket client = await server.first;
      client.write(
        '${jsonEncode(<String, Object?>{
          'handlePath': '/req/ipc',
          'appId': 'org.localsend.localsend_app',
          'isDirectoryMode': false,
          'multiple': true,
          'acceptLabel': '_Send',
          'dialogTitle': 'Choose files',
          'currentFolder': tempDir.path,
          'saveMode': false,
          'suggestedName': null,
        })}\n',
      );
      await client.flush();
      final String reply = await utf8.decoder.bind(client).join();
      await client.close();
      return reply.trim();
    }();

    bool settled = false;
    final PortalFileChooserService service = PortalFileChooserService()
      ..onSettled = () => settled = true;
    final PortalPickRequest? req = await service.connectIpc(socketPath);

    expect(req, isNotNull);
    expect(req!.handlePath, '/req/ipc');
    expect(req.appId, 'org.localsend.localsend_app');
    expect(req.actionLabel, 'Send');
    expect(req.multiple, isTrue);
    expect(req.currentFolder, tempDir.path);

    final String pickedPath = '${tempDir.path}/hello world.txt';
    await service.completeRequest(req, <String>[pickedPath]);

    final Map<String, dynamic> decoded =
        jsonDecode(await serverReply) as Map<String, dynamic>;
    expect(settled, isTrue);
    expect(decoded['response'], 0);
    expect(decoded['writable'], isTrue);
    expect(decoded['uris'], <String>[Uri.file(pickedPath).toString()]);
  });

  testWidgets(
    'PortalPickHeader and PortalPickBar render open-mode metadata and selection',
    (WidgetTester tester) async {
      final Directory tempDir = Directory.systemTemp.createTempSync(
        'defile_portal_open_',
      );
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });
      final File fileA = File('${tempDir.path}/alpha.txt')
        ..writeAsStringSync('hello');
      final File fileB = File('${tempDir.path}/beta.png')
        ..writeAsStringSync('world!');

      final _FakeFs fs = _FakeFs();
      final ThemeService themeService = Get.put<ThemeService>(ThemeService());
      themeService.animationsEnabled.value = false;
      final ExplorerTabsController tabs = Get.put<ExplorerTabsController>(
        ExplorerTabsController(fs),
      );
      final ExplorerTab tab = tabs.addTab(path: tempDir.path);
      tab.controller.currentPath.value = tempDir.path;

      final PortalPickController picker = Get.put<PortalPickController>(
        PortalPickController(),
      );
      picker.queue.add(
        PortalPickRequest(
          handlePath: '/req/open',
          appId: 'org.mozilla.firefox',
          isDirectoryMode: false,
          multiple: true,
          acceptLabel: '_Upload',
          dialogTitle: 'Choose files to upload',
          currentFolder: tempDir.path,
        ),
      );

      await tester.pumpWidget(
        _themed(
          const SizedBox(
            width: 800,
            height: 200,
            child: Column(
              children: [PortalPickHeader(), Spacer(), PortalPickBar()],
            ),
          ),
        ),
      );

      expect(find.text('Choose files to upload'), findsOneWidget);
      expect(find.text('Firefox'), findsOneWidget);
      expect(find.text('Multi-select'), findsOneWidget);
      expect(find.text('Upload'), findsOneWidget);
      expect(find.text('Cancel'), findsOneWidget);
      expect(find.text('Select one or more files'), findsOneWidget);

      final rust.FileEntry entryA = rust.FileEntry(
        name: 'alpha.txt',
        path: fileA.path,
        isDirectory: false,
        isFile: true,
        sizeBytes: BigInt.from(5),
        modifiedSeconds: 0,
      );
      final rust.FileEntry entryB = rust.FileEntry(
        name: 'beta.png',
        path: fileB.path,
        isDirectory: false,
        isFile: true,
        sizeBytes: BigInt.from(6),
        modifiedSeconds: 0,
      );

      tab.controller.selection.assignAll(<rust.FileEntry>[entryA]);
      await tester.pump();
      expect(find.text('alpha.txt'), findsOneWidget);

      tab.controller.selection.assignAll(<rust.FileEntry>[entryA, entryB]);
      await tester.pump();
      expect(find.text('2 selected'), findsOneWidget);
      expect(find.text('alpha.txt, beta.png'), findsOneWidget);
    },
  );

  testWidgets(
    'PortalPickBar renders save-mode destination badge and suggested file name',
    (WidgetTester tester) async {
      final Directory tempDir = Directory.systemTemp.createTempSync(
        'defile_portal_save_',
      );
      addTearDown(() {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      });

      final _FakeFs fs = _FakeFs();
      Get.put<ThemeService>(ThemeService()).animationsEnabled.value = false;
      final ExplorerTabsController tabs = Get.put<ExplorerTabsController>(
        ExplorerTabsController(fs),
      );
      final ExplorerTab tab = tabs.addTab(path: tempDir.path);
      tab.controller.currentPath.value = tempDir.path;

      final PortalPickController picker = Get.put<PortalPickController>(
        PortalPickController(),
      );
      picker.saveName.value = 'report.pdf';
      picker.queue.add(
        PortalPickRequest(
          handlePath: '/req/save',
          appId: 'com.example.Editor',
          isDirectoryMode: false,
          multiple: false,
          acceptLabel: '_Save',
          dialogTitle: 'Save Document',
          currentFolder: tempDir.path,
          saveMode: true,
          suggestedName: 'report.pdf',
        ),
      );

      await tester.pumpWidget(
        _themed(
          const SizedBox(
            width: 820,
            height: 200,
            child: Column(
              children: [PortalPickHeader(), Spacer(), PortalPickBar()],
            ),
          ),
        ),
      );

      expect(find.text('Save Document'), findsOneWidget);
      expect(find.text('Editor'), findsOneWidget);
      expect(find.text('Name'), findsOneWidget);
      expect(find.text('report.pdf'), findsOneWidget);
      expect(find.text('Save'), findsOneWidget);
    },
  );

  testWidgets(
    'AppSidebar in portalMode hides Defile header, Trash, and empty favorites dropzone',
    (WidgetTester tester) async {
      Get.put<ThemeService>(ThemeService());
      Get.put<FavoritesService>(FavoritesService());
      final FileExplorerController controller = FileExplorerController(
        _FakeFs(),
      );
      controller.quickPlaces.assignAll(<rust_system.Place>[
        const rust_system.Place(
          label: 'Home',
          path: '/home/user',
          kind: rust_system.PlaceKind.home,
        ),
        const rust_system.Place(
          label: 'Trash',
          path: '/home/user/.local/share/Trash',
          kind: rust_system.PlaceKind.trash,
        ),
      ]);

      await tester.pumpWidget(
        _themed(
          SizedBox(
            width: 240,
            height: 500,
            child: AppSidebar(controller: controller, portalMode: true),
          ),
        ),
      );

      expect(find.text('Home'), findsOneWidget);
      expect(find.text('Trash'), findsNothing);
      expect(find.text('Defile'), findsNothing);
      expect(find.text('Drop folder to favorite'), findsNothing);
    },
  );

  testWidgets(
    'FileExplorerPage switches to dedicated portal chrome when request is active',
    (WidgetTester tester) async {
      final _FakeFs fs = _FakeFs();
      final ThemeService theme = Get.put<ThemeService>(ThemeService());
      theme.animationsEnabled.value = false;
      Get.put<WindowControlsService>(WindowControlsService());
      Get.put<FavoritesService>(FavoritesService());
      Get.put<ExplorerTabsController>(ExplorerTabsController(fs));
      final PortalPickController picker = Get.put<PortalPickController>(
        PortalPickController(),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.dark(
            palette: AppPalettes.defile,
            accentPreset: AppAccents.amber,
          ),
          home: const FileExplorerPage(),
        ),
      );
      await tester.pump();

      // Normal Defile layout shows tab bar, status bar, split controls, settings.
      expect(find.byType(ExplorerTabBar), findsOneWidget);
      expect(find.byType(ExplorerStatusBar), findsOneWidget);
      expect(find.byType(ExplorerSplitControls), findsOneWidget);
      expect(find.byTooltip('Settings'), findsOneWidget);
      expect(find.byType(PortalPickHeader), findsNothing);
      expect(find.byType(PortalPickBar), findsNothing);

      // Activating a portal request switches to the dedicated chooser shell.
      picker.queue.add(
        PortalPickRequest(
          handlePath: '/req/ui',
          appId: 'org.gnome.TextEditor',
          isDirectoryMode: false,
          multiple: false,
          acceptLabel: 'Open',
          dialogTitle: 'Open Document',
        ),
      );
      await tester.pump();

      expect(find.byType(PortalPickHeader), findsOneWidget);
      expect(find.byType(PortalPickBar), findsOneWidget);
      expect(find.text('Open Document'), findsOneWidget);
      expect(find.text('TextEditor'), findsOneWidget);
      expect(find.byTooltip('New folder (Ctrl+Shift+N)'), findsOneWidget);

      // Regular Defile chrome is hidden in portal chooser mode.
      expect(find.byType(ExplorerTabBar), findsNothing);
      expect(find.byType(ExplorerStatusBar), findsNothing);
      expect(find.byType(ExplorerSplitControls), findsNothing);
      expect(find.byTooltip('Settings'), findsNothing);
    },
  );
}
