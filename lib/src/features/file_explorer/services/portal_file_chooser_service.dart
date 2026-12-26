import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:path/path.dart' as p;

/// Manages the portal FileChooser integration on Linux.
///
/// The D-Bus backend (`org.freedesktop.impl.portal.desktop.defile`) is served
/// by the lightweight Rust `defile-portal` helper binary (no GTK/Flutter).
/// When an app asks `xdg-desktop-portal` for a file dialog, `defile-portal`
/// spawns `defile --portal-pick <unix-socket>` on demand. This service handles
/// that IPC channel in picker mode and installs/removes the portal registration
/// files from Settings.
class PortalFileChooserService {
  static const String busName = 'org.freedesktop.impl.portal.desktop.defile';

  Socket? _ipcSocket;
  bool _settled = false;
  void Function()? onSettled;

  /// Connects to the Unix domain socket created by `defile-portal`, reads the
  /// initial JSON request line, and listens for remote cancellation (`close`
  /// message or socket EOF) while the dialog is open.
  Future<PortalPickRequest?> connectIpc(
    String socketPath, {
    void Function()? onRemoteClose,
  }) async {
    try {
      final Socket socket = await Socket.connect(
        InternetAddress(socketPath, type: InternetAddressType.unix),
        0,
      );
      _ipcSocket = socket;

      final Completer<PortalPickRequest?> firstRequest =
          Completer<PortalPickRequest?>();
      final StringBuffer buffer = StringBuffer();

      socket.listen(
        (List<int> chunk) {
          buffer.write(utf8.decode(chunk, allowMalformed: true));
          final String current = buffer.toString();
          final int newline = current.indexOf('\n');
          if (newline < 0) return;

          final List<String> lines = current.split('\n');
          buffer
            ..clear()
            ..write(lines.removeLast());

          for (final String rawLine in lines) {
            final String line = rawLine.trim();
            if (line.isEmpty) continue;

            try {
              final Object? decoded = jsonDecode(line);
              if (decoded is! Map<String, dynamic>) continue;

              if (!firstRequest.isCompleted) {
                firstRequest.complete(PortalPickRequest.fromJson(decoded));
              } else if (decoded['type'] == 'close' && !_settled) {
                _settled = true;
                onRemoteClose?.call();
              }
            } catch (e) {
              debugPrint('Portal picker received invalid IPC message: $e');
              if (!firstRequest.isCompleted) {
                firstRequest.complete(null);
              }
            }
          }
        },
        onError: (Object error) {
          debugPrint('Portal picker IPC error: $error');
          if (!firstRequest.isCompleted) {
            firstRequest.complete(null);
          } else if (!_settled) {
            _settled = true;
            onRemoteClose?.call();
          }
        },
        onDone: () {
          if (!firstRequest.isCompleted) {
            firstRequest.complete(null);
          } else if (!_settled) {
            _settled = true;
            onRemoteClose?.call();
          }
        },
        cancelOnError: true,
      );

      return await firstRequest.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () => null,
      );
    } catch (e) {
      debugPrint('Failed to connect to portal IPC socket: $e');
      return null;
    }
  }

  /// Replies to `defile-portal` with the chosen file paths and closes IPC.
  Future<void> completeRequest(
    PortalPickRequest request,
    List<String> paths,
  ) async {
    await _sendAndClose(<String, Object?>{
      'response': 0,
      'uris': paths.map((String path) => Uri.file(path).toString()).toList(),
      'writable': true,
    });
  }

  /// Replies to `defile-portal` with "cancelled" and closes IPC.
  Future<void> cancelRequest(PortalPickRequest request) async {
    await _sendAndClose(<String, Object?>{'response': 1});
  }

  Future<void> _sendAndClose(Map<String, Object?> payload) async {
    if (_settled) return;
    _settled = true;

    final Socket? socket = _ipcSocket;
    _ipcSocket = null;

    if (socket != null) {
      try {
        socket.write('${jsonEncode(payload)}\n');
        await socket.flush();
      } catch (_) {}
      try {
        await socket.close();
      } catch (_) {}
    }

    onSettled?.call();
  }

  // ==========================================
  // Portal registration (xdg-desktop-portal side)
  // ==========================================

  String get _home => Platform.environment['HOME'] ?? '~';

  String get _portalDir => '$_home/.local/share/xdg-desktop-portal/portals';

  String get portalPortalFilePath => '$_portalDir/defile.portal';

  String get _configDir {
    final String configHome =
        Platform.environment['XDG_CONFIG_HOME'] ?? '~/.config';
    return configHome.startsWith('~')
        ? configHome.replaceFirst('~', _home)
        : configHome;
  }

  String get _installedPortalHelperPath => '$_home/.local/bin/defile-portal';

  /// Legacy systemd unit from the pre-split `--dbus-portal` implementation.
  String get _legacyPortalUnitPath =>
      '$_configDir/systemd/user/defile-portal.service';

  /// All portal preference files we may touch: the desktop-specific
  /// `<desktop>-portals.conf` first, then the generic one.
  List<String> get _portalConfPaths {
    final List<String> paths = <String>[
      '$_configDir/xdg-desktop-portal/portals.conf',
    ];
    final String? desktop = Platform.environment['XDG_CURRENT_DESKTOP'];
    if (desktop != null && desktop.isNotEmpty) {
      paths.insert(0, '$_configDir/${desktop.toLowerCase()}-portals.conf');
    }
    return paths;
  }

  bool get isRegisteredAsPortal => File(portalPortalFilePath).existsSync();

  /// Installs `defile.portal`, the D-Bus activation file pointing at the
  /// lightweight `defile-portal` helper binary, and prepends Defile to the
  /// FileChooser preference list in `portals.conf`. Restarts
  /// `xdg-desktop-portal` once so the settings change takes effect immediately.
  Future<void> registerAsPortal() async {
    final String daemonExec = await _preparePortalDaemonBinary();
    final String launcherExec = _escapeExecArg(_launcherExecutable);

    await _removeLegacyPortalUnit();

    final Directory dir = Directory(_portalDir);
    await dir.create(recursive: true);
    await File(portalPortalFilePath).writeAsString(_portalFileContents);

    final File activationFile = File(dbusActivationFilePath);
    await activationFile.parent.create(recursive: true);
    await activationFile.writeAsString(
      _dbusActivationContents(
        daemonPath: _escapeExecArg(daemonExec),
        launcherPath: launcherExec,
      ),
    );

    for (final String confPath in _portalConfPaths) {
      await File(confPath).parent.create(recursive: true);
      await File(confPath).writeAsString(
        mergePortalConf(await _readConf(confPath), includeDefile: true),
      );
    }

    await _stopPortalDaemon();
    await _restartPortalDaemon();
  }

  /// Removes the registration and stops any running `defile-portal` helper.
  /// The FileChooser preference reverts to the previous backend; other lines
  /// are left untouched.
  Future<void> unregisterPortal() async {
    final File portalFile = File(portalPortalFilePath);
    if (portalFile.existsSync()) await portalFile.delete();

    final File activationFile = File(dbusActivationFilePath);
    if (activationFile.existsSync()) await activationFile.delete();

    await _removeLegacyPortalUnit();
    await _stopPortalDaemon();

    for (final String confPath in _portalConfPaths) {
      final File conf = File(confPath);
      if (!conf.existsSync()) continue;
      final String updated = mergePortalConf(
        await _readConf(confPath),
        includeDefile: false,
      );
      if (updated.trim().isEmpty) {
        await conf.delete();
      } else {
        await conf.writeAsString(updated);
      }
    }

    await _restartPortalDaemon();
  }

  Future<String> _preparePortalDaemonBinary() async {
    final String? sourcePath = _findPortalDaemonSource();
    if (sourcePath == null) {
      throw StateError(
        'Helper binary defile-portal not found. Reinstall Defile to enable '
        'portal file dialogs.',
      );
    }

    final bool fromAppImage =
        (Platform.environment['APPIMAGE']?.isNotEmpty ?? false) ||
        sourcePath.startsWith('/tmp/.mount_');
    if (!fromAppImage) {
      return sourcePath;
    }

    // Copy the small pure-Rust helper out of the AppImage squashfs so D-Bus
    // activation never mounts the AppImage while idle.
    final File target = File(_installedPortalHelperPath);
    await target.parent.create(recursive: true);
    final File temp = File('${target.path}.tmp.$pid');
    await File(sourcePath).copy(temp.path);
    await Process.run('chmod', <String>['755', temp.path]);
    await temp.rename(target.path);
    return target.path;
  }

  String? _findPortalDaemonSource() {
    final String exeDir = p.dirname(Platform.resolvedExecutable);
    final List<String> candidates = <String>[
      p.join(exeDir, 'defile-portal'),
      p.join(exeDir, '..', 'lib', 'defile', 'defile-portal'),
      p.join(exeDir, '..', 'libexec', 'defile-portal'),
      '/opt/defile/defile-portal',
      '/usr/lib/defile/defile-portal',
      '/usr/libexec/defile-portal',
      '/usr/bin/defile-portal',
      _installedPortalHelperPath,
    ];

    for (final String candidate in candidates) {
      if (File(candidate).existsSync()) {
        return p.normalize(candidate);
      }
    }
    return null;
  }

  Future<void> _stopPortalDaemon() async {
    try {
      await Process.run('pkill', <String>['-x', 'defile-portal']);
    } catch (_) {}
  }

  Future<void> _removeLegacyPortalUnit() async {
    final File unit = File(_legacyPortalUnitPath);
    if (!unit.existsSync()) return;
    try {
      await Process.run('systemctl', <String>[
        '--user',
        'stop',
        'defile-portal.service',
      ]);
      await unit.delete();
      await Process.run('systemctl', <String>['--user', 'daemon-reload']);
    } catch (_) {}
  }

  Future<String> _readConf(String path) async {
    final File file = File(path);
    return file.existsSync() ? await file.readAsString() : '';
  }

  /// Rewrites a `portals.conf` either adding (`includeDefile: true`) or
  /// removing (`includeDefile: false`) Defile from the FileChooser list while
  /// keeping other portal entries and the default fallback intact.
  static String mergePortalConf(String existing, {required bool includeDefile}) {
    final List<String> otherLines = <String>[];
    String? rawChooser;
    String? rawDefault;

    for (final String rawLine in existing.split('\n')) {
      final String line = rawLine.trim();
      if (line.isEmpty || line == '[preferred]') continue;
      if (line.startsWith('org.freedesktop.impl.portal.FileChooser=')) {
        rawChooser = line.split('=').sublist(1).join('=').trim();
      } else if (line.startsWith('default=')) {
        rawDefault = line.split('=').sublist(1).join('=').trim();
      } else {
        otherLines.add(line);
      }
    }

    final List<String> backends = <String>[
      for (final String item in (rawChooser ?? '').split(';'))
        if (item.trim().isNotEmpty && item.trim() != 'defile') item.trim(),
    ];

    if (includeDefile) {
      if (rawChooser == null && backends.isEmpty) {
        backends.add('gtk');
      }
      backends.insert(0, 'defile');
    }

    final String? chooserLine = backends.isEmpty ? null : backends.join(';');
    final String? defLine = includeDefile
        ? (rawDefault == null || rawDefault.isEmpty ? 'gtk' : rawDefault)
        : (rawDefault == null || rawDefault.isEmpty ? null : rawDefault);

    // If disabling leaves only our own default fallback with no FileChooser
    // override and no other entries, return empty so the caller can drop the
    // file it created.
    if (!includeDefile &&
        otherLines.isEmpty &&
        (chooserLine == null || chooserLine == 'gtk') &&
        (defLine == null || defLine == 'gtk')) {
      return '';
    }

    final StringBuffer buffer = StringBuffer('[preferred]\n');
    if (chooserLine != null) {
      buffer.writeln('org.freedesktop.impl.portal.FileChooser=$chooserLine');
    }
    if (defLine != null) {
      buffer.writeln('default=$defLine');
    }
    for (final String extra in otherLines) {
      buffer.writeln(extra);
    }
    return buffer.toString();
  }

  /// Restarting the portal daemon reliably takes two steps: after a session
  /// crash the daemon can end up running OUTSIDE any systemd unit (spawned
  /// directly by dbus-daemon), and `systemctl --user restart` then only
  /// starts a second instance that loses the name race and exits while the
  /// stale one stays. Kill the process first, then start the unit fresh.
  /// The anchored pattern spares xdg-desktop-portal-gtk / -hyprland.
  Future<void> _restartPortalDaemon() async {
    await Process.run('pkill', <String>[
      '-f',
      '^/usr/(lib|libexec)/xdg-desktop-portal\$',
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 800));
    final ProcessResult result = await Process.run('systemctl', <String>[
      '--user',
      'start',
      'xdg-desktop-portal.service',
    ]);
    if (result.exitCode != 0) {
      debugPrint('xdg-desktop-portal failed to start: ${result.stderr}');
    }
  }

  static const String _portalFileContents =
      '''
[portal]
DBusName=$busName
Interfaces=org.freedesktop.impl.portal.FileChooser;
''';

  /// Path of the D-Bus activation file for the backend bus name.
  String get dbusActivationFilePath =>
      '$_home/.local/share/dbus-1/services/$busName.service';

  /// Lets xdg-desktop-portal auto-start the lightweight `defile-portal` daemon
  /// on demand. The daemon spawns Defile's Flutter UI only while a file dialog
  /// is actually open.
  String _dbusActivationContents({
    required String daemonPath,
    required String launcherPath,
  }) {
    return '''
[D-BUS Service]
Name=$busName
Exec="$daemonPath" --exec "$launcherPath"
''';
  }

  static String get _launcherExecutable =>
      Platform.environment['APPIMAGE'] ?? Platform.resolvedExecutable;

  static String _escapeExecArg(String value) =>
      value.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
}

/// The data the picker UI needs about one open dialog request.
class PortalPickRequest {
  PortalPickRequest({
    required this.handlePath,
    required this.appId,
    required this.isDirectoryMode,
    required this.multiple,
    required this.acceptLabel,
    this.dialogTitle = '',
    this.currentFolder,
    this.saveMode = false,
    this.suggestedName,
  });

  factory PortalPickRequest.fromJson(Map<String, dynamic> json) {
    return PortalPickRequest(
      handlePath: (json['handlePath'] as String?) ?? '',
      appId: (json['appId'] as String?) ?? '',
      isDirectoryMode: (json['isDirectoryMode'] as bool?) ?? false,
      multiple: (json['multiple'] as bool?) ?? false,
      acceptLabel: (json['acceptLabel'] as String?) ?? '',
      dialogTitle: (json['dialogTitle'] as String?) ?? '',
      currentFolder: json['currentFolder'] as String?,
      saveMode: (json['saveMode'] as bool?) ?? false,
      suggestedName: json['suggestedName'] as String?,
    );
  }

  /// The frontend request object path.
  final String handlePath;

  /// Bus name / app id of the application that asked for the dialog.
  final String appId;

  /// True when the caller wants a directory (`mode='opendirectory'`).
  final bool isDirectoryMode;

  final bool multiple;

  /// Label for the confirm button, e.g. "Open" / "Select".
  final String acceptLabel;

  /// Dialog title passed by the caller (`OpenFile` / `SaveFile` `title` arg).
  final String dialogTitle;

  /// Directory the caller wants the dialog to start in.
  final String? currentFolder;

  /// True for SaveFile requests: the picker must produce one file path that
  /// does not have to exist yet (typically current folder + typed name).
  final bool saveMode;

  /// File name the caller suggests for SaveFile (`current_name`, or the
  /// basename of `current_file`).
  final String? suggestedName;

  /// Optional tab id when a request opens a dedicated tab.
  int? tabId;

  String get _defaultTitle {
    if (saveMode) return 'Save File';
    if (isDirectoryMode) return multiple ? 'Select Folders' : 'Select Folder';
    return multiple ? 'Open Files' : 'Open File';
  }

  String get title {
    final String cleanedTitle = _stripMnemonic(dialogTitle);
    if (cleanedTitle.isNotEmpty) return cleanedTitle;
    final String cleanedAccept = _stripMnemonic(acceptLabel);
    if (cleanedAccept.isNotEmpty) return cleanedAccept;
    return _defaultTitle;
  }

  /// Label for the primary confirm button in the picker footer.
  String get actionLabel {
    final String cleanedAccept = _stripMnemonic(acceptLabel);
    if (cleanedAccept.isNotEmpty) return cleanedAccept;
    if (saveMode) return 'Save';
    if (isDirectoryMode) return 'Select Folder';
    return 'Open';
  }

  /// Strips GTK/Qt mnemonic underscores (`_Open` -> `Open`) while preserving
  /// escaped `\_\_` pairs as literal underscores.
  static String _stripMnemonic(String raw) {
    final String trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    return trimmed
        .replaceAll('__', '\x00')
        .replaceAll('_', '')
        .replaceAll('\x00', '_');
  }
}
